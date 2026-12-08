// Gedeeld door de horloge-app en de watchface: versie en release-signing.
//
// Versie: dezelfde als de telefoon-app (app/pubspec.yaml, "version: 1.2.3+45").
// De horloge-app deelt het package nl.ontola.babywatch met de telefoon, dus
// Google Play eist een eigen versionCode: buildnummer + 2.000.000.
// Signing: de uploadsleutel uit key.properties in de root van de repo (zie
// docs/release.md); zonder dat bestand tekent release met de debugsleutel.
import java.util.Properties

val pubspecVersion: String = rootProject.file("../app/pubspec.yaml").readLines()
    .first { it.startsWith("version:") }
    .substringAfter("version:").trim()
extra["bwVersionName"] = pubspecVersion.substringBefore('+')
extra["bwBuildNumber"] = pubspecVersion.substringAfter('+', "1").toInt()

val keyProps = Properties().apply {
    val f = rootProject.file("../key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
extra["bwKeyProps"] = keyProps
