"""Run the phone sign-in and native offline delivery against one loopback TLS origin."""
import base64
import http.client
import json
import os
from pathlib import Path
import ssl
import subprocess
import tempfile
from threading import Thread
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

ROOT = Path(__file__).resolve().parents[1]


def encrypted_identity(devices, role):
    grant = json.loads((devices / "grant").read_text())
    agent = next(agent for agent, r in grant["roles"].items() if r == role)
    secret = (devices / (role + "-secret")).read_bytes()
    key, dek = os.urandom(32), os.urandom(32)
    nonce, wrap_nonce = os.urandom(12), os.urandom(12)

    def b64(value):
        return base64.b64encode(value).decode()

    return {
        "owner_email": role + "@example.invalid", "agent_subject": agent,
        "drive_subject": grant["drive"], "format_version": 2,
        "encryption_algorithm": "AES-GCM", "nonce": b64(nonce),
        "encrypted_secret": b64(AESGCM(dek).encrypt(nonce, secret, None)),
        "wrappers": [{"wrapper_type": "atomic-assisted", "salt": "fixture",
                      "wrapped_dek": b64(AESGCM(key).encrypt(wrap_nonce, dek, None)),
                      "wrap_nonce": b64(wrap_nonce)}],
    }, {"key": b64(key)}


class Provider(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def handle_request(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        run = self.server.run_dir
        if self.path.startswith("/api/cloud-vault/") or self.path == "/object":
            backend = http.client.HTTPConnection("127.0.0.1", int((run / "backend-port").read_text()))
            headers = {k: self.headers[k] for k in ("Authorization", "Content-Type") if k in self.headers}
            try:
                backend.request(self.command, self.path, body, headers)
                response = backend.getresponse()
                code, payload = response.status, response.read()
            finally:
                backend.close()
        else:
            code, data = self.account(run)
            payload = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def account(self, run):
        # The fixture approves exactly two synthetic device links, in test order.
        identities = self.server.identities
        if self.command == "POST" and self.path == "/api/device-link" and len(identities) < 2:
            role = ("writer", "reader")[len(identities)]
            identities[role] = encrypted_identity(Path((run / "devices").read_text()), role)
            return 200, {"device_code": "code-" + role, "user_code": "TEST-" + role,
                         "interval": 1, "expires_in": 300}
        for role, (envelope, key) in identities.items():
            if self.path == "/api/device-link/code-" + role:
                return 200, {"state": "approved", "token": role}
            if self.headers.get("Authorization") != "Bearer " + role:
                continue
            if self.path == "/api/me":
                return 200, {"email": envelope["owner_email"]}
            if self.path == "/api/recovery-secret":
                return 200, envelope
            if self.path == "/api/recovery-secret/assisted-key":
                return 200, key
        return 403, {}

    do_GET = do_POST = do_PUT = handle_request


def main(run):
    def openssl(*args):
        subprocess.run(["openssl", *args], cwd=run, check=True, stderr=subprocess.DEVNULL)

    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj",
            "/CN=Babywatch local fixture CA", "-addext", "basicConstraints=critical,CA:TRUE",
            "-keyout", "ca.key", "-out", "ca.pem")
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
            "-keyout", "server.key", "-out", "server.csr")
    (run / "extensions").write_text("subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n")
    openssl("x509", "-req", "-days", "1", "-in", "server.csr", "-CA", "ca.pem",
            "-CAkey", "ca.key", "-CAcreateserial", "-extfile", "extensions", "-out", "server.pem")
    with ThreadingHTTPServer(("127.0.0.1", 0), Provider) as server:
        server.run_dir, server.identities = run, {}
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(run / "server.pem", run / "server.key")
        server.socket = context.wrap_socket(server.socket, server_side=True)
        (run / "origin").write_text(f"https://localhost:{server.server_port}")
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run(["cargo", "test", "--locked", "--features", "shared-vault-log",
                            "--test", "shared_vault", "--", "--nocapture"], cwd=ROOT / "core",
                           env={**os.environ, "BABYWATCH_PROVIDER_FIXTURE": str(run),
                                "SSL_CERT_FILE": str(run / "ca.pem")}, check=True)
        finally:
            server.shutdown()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="babywatch-provider-") as directory:
        main(Path(directory))
