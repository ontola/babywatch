"""Build one Babywatch candidate in a disposable Actions checkout."""
import base64
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
BUNDLE = "nl.ontola.babywatch"
OUTPUT = ROOT / "candidate"


def validate(target, operation, number):
    if target not in ("phone", "wear", "watchface", "ios"):
        raise ValueError("Unknown target")
    if operation not in ("check", "sign", "internal"):
        raise ValueError("Unknown operation")
    if not re.fullmatch(r"[1-9][0-9]{0,6}", number) or int(number) >= 2_000_000:
        raise ValueError("Build number must be 1..1999999")
    return int(number) + (2_000_000 if target == "wear" else 0)


def set_version(source, number):
    # The Wear Gradle script reads pubspec directly, unlike Flutter.
    data, count = re.subn(r"(?m)^(version: \d+\.\d+\.\d+)\+\d+$", rf"\g<1>+{number}", source)
    if count != 1:
        raise ValueError("Expected one version in app/pubspec.yaml")
    # flutter pub get generates the plugin registrant before Gradle selects
    # release dependencies. Keep the dev-only integration_test plugin out of
    # the disposable store checkout, including any subsequent pub get.
    return re.sub(r"(?m)^  integration_test:\n    sdk: flutter\n", "", data)


def required(name):
    value = os.environ.get(name)
    if not value:
        raise ValueError(f"Set {name} in the GitHub environment")
    return value


def property_value(value):
    # java.util.Properties.load(InputStream) reads Latin-1 plus Unicode escapes.
    data = value.encode("utf-16-be")
    return "".join("\\u" + data[i:i+2].hex() for i in range(0, len(data), 2))


def signing(temp):
    store = temp / "upload.jks"
    props = dict(storeFile=str(store), storePassword=required("ANDROID_KEYSTORE_PASSWORD"),
                 keyAlias=required("ANDROID_KEY_ALIAS"), keyPassword=required("ANDROID_KEY_PASSWORD"))
    if props["keyAlias"].lower() == "androiddebugkey":
        raise ValueError("Use the Play upload key")
    store.write_bytes(base64.b64decode(required("ANDROID_KEYSTORE_BASE64"), validate=True))
    with (ROOT / "key.properties").open("x", encoding="ascii") as output:
        for key, value in props.items():
            output.write(f"{key}={property_value(value)}\n")


def verify_ipa(path, number):
    with zipfile.ZipFile(path) as archive:
        files = [p for p in archive.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info.plist", p)]
        if len(files) != 1:
            raise ValueError("Expected one iOS app")
        info = plistlib.loads(archive.read(files[0]))
    if (info["CFBundleIdentifier"], info["CFBundleVersion"]) != (BUNDLE, number):
        raise ValueError("Unexpected IPA identity or build")


def build(target, operation, number, temp):
    signed = operation != "check"
    if signed and target != "ios" and not (ROOT / "key.properties").is_file():
        raise ValueError("Missing signing configuration")
    if target in ("ios", "phone"):
        flags = ["--release", f"--build-number={number}"]
        dsn = os.environ.get("MOBILE_SENTRY_DSN", "")
        if dsn:
            if not re.fullmatch(r"https://[a-zA-Z0-9_-]+@[a-zA-Z0-9.-]+(:[0-9]+)?/[0-9]+", dsn):
                raise ValueError("Expected a public HTTPS project DSN")
            flags += ["--dart-define=MOBILE_SENTRY_DSN=" + os.environ["MOBILE_SENTRY_DSN"],
                      f"--dart-define=MOBILE_BUILD={number}"]
        else:
            print("::notice::Mobile Sentry disabled for this build")
        if target == "ios":
            if not signed:
                subprocess.run(["flutter", "build", "ios", "--no-codesign", *flags], cwd=APP, check=True)
                return
            options = temp / "babywatch-signing/ExportOptions.plist"
            subprocess.run(["flutter", "build", "ipa", f"--export-options-plist={options}", *flags],
                           cwd=APP, check=True)
            result, = (APP / "build/ios/ipa").glob("*.ipa")
            verify_ipa(result, number)
        else:
            subprocess.run(["flutter", "build", "appbundle", "--target-platform", "android-arm64", *flags],
                           cwd=APP, check=True)
            result = APP / "build/app/outputs/bundle/release/app-release.aab"
    else:
        module = "app" if target == "wear" else "watchface"
        subprocess.run(["./gradlew", "--no-daemon", f":{module}:bundleRelease"], cwd=ROOT / "wear", check=True)
        result, = (ROOT / "wear" / module / "build/outputs/bundle/release").glob("*.aab")
    if signed:
        if target != "ios":
            # Verify against the expected alias, even for a self-signed upload key.
            subprocess.run(["jarsigner", "-verify", "-strict", "-keystore", str(temp / "upload.jks"),
                            "-storepass:env", "ANDROID_KEYSTORE_PASSWORD", str(result),
                            required("ANDROID_KEY_ALIAS")], check=True)
        OUTPUT.mkdir()
        shutil.copyfile(result, OUTPUT / (target + result.suffix))


def main(command):
    os.umask(0o077)
    temp = Path(required("RUNNER_TEMP"))
    target, operation, number = map(required, ("TARGET", "OPERATION", "BUILD_NUMBER"))
    event = os.environ.get("GITHUB_EVENT_NAME")
    if not ((event == "workflow_dispatch" and os.environ.get("GITHUB_REF") == "refs/heads/main")
            or (event == "pull_request" and operation == "check")):
        raise ValueError("Only dispatch from main or check a pull request")
    code = validate(target, operation, number)
    if command == "version":
        path = APP / "pubspec.yaml"
        path.write_text(set_version(path.read_text(), number))
        print(f"Building {target}, version code {code}, operation {operation}")
    elif command == "android-signing" and target != "ios" and operation != "check":
        signing(temp)
    elif command == "build":
        build(target, operation, number, temp)
    else:
        raise ValueError("Invalid store command")


if __name__ == "__main__":
    main(sys.argv[1])
