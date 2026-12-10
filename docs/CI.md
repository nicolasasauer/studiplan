# CI/CD

Alle Workflows liegen in `.github/workflows/`. Sie laufen ausschließlich auf
GitHub-gehosteten Runnern (keine self-hosted Runner – das Repo ist öffentlich).

| Workflow | Auslöser | Was passiert |
| --- | --- | --- |
| `ci.yml` | jeder PR, jeder Push auf `main` | Generierte Dateien aktuell, Format, `flutter analyze`, `flutter test`, Builds für Android (Debug-APK), Linux, Windows; Lint + Build der Web-App |
| `release.yml` | Tag `v*` (z. B. `v1.2.0`) | Tests, signierte Release-APK + AAB, GitHub-Release mit Versionshinweisen aus den Commits |
| `flutter-build-desktop.yml` | Push auf `main` (Flutter-Änderungen) | Desktop-Pakete (Linux, Windows, MSIX) in den Vorab-Release `desktop-latest` |
| `docker-publish.yml` | Push auf `main` | Docker-Image der Web-App nach `ghcr.io` |

## Flutter-Version

Die Flutter-Version steht an **einer** Stelle: `flutter_app/.fvmrc`. Alle
Workflows lesen sie über die gemeinsame Action `.github/actions/setup-flutter`
(die auch Java/Gradle-Cache und `flutter pub get --enforce-lockfile`
erledigt). Für ein Flutter-Update nur diese Datei ändern. Wer
[FVM](https://fvm.app) nutzt, bekommt lokal automatisch dieselbe Version.

## Lokal dasselbe prüfen wie die CI

```bash
cd flutter_app
flutter pub get && git diff --exit-code      # generierte Dateien aktuell?
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test --reporter failures-only
```

Formatieren statt nur prüfen: `dart format .`

## Secrets für Releases (vom Besitzer anzulegen)

Der Release-Workflow braucht den Android-Signaturschlüssel. Er kommt
**ausschließlich** aus Repo-Secrets; im Repo liegt nie ein Schlüssel
(`*.jks`, `*.keystore` und `android/key.properties` sind in `.gitignore`).

| Secret | Pflicht | Inhalt |
| --- | --- | --- |
| `KEYSTORE_BASE64` | ja | Keystore-Datei (`.jks`), Base64-kodiert |
| `KEYSTORE_PASSWORD` | ja | Passwort des Keystores |
| `KEY_ALIAS` | ja | Alias des Schlüssels im Keystore |
| `KEY_PASSWORD` | nein | Passwort des Schlüssels, falls es vom Keystore-Passwort abweicht |

Die Namen sind dieselben wie in den früheren Workflows
(`flutter-build.yml`, `release_google_play.yml`). Wurden sie damals angelegt,
ist nichts weiter zu tun.

**Wichtig:** Ist die App schon bei Google Play, muss es derselbe
(Upload-)Schlüssel sein wie bisher – mit einem neuen Schlüssel nimmt Play
keine Updates an. Den Keystore sicher außerhalb des Repos sichern; geht er
verloren, lässt sich die App (ohne Play App Signing) nicht mehr aktualisieren.

### 1. Keystore erzeugen (nur wenn noch keiner existiert)

```bash
keytool -genkeypair -v -keystore studiplan-release.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

### 2. Base64 erzeugen

```bash
# Linux
base64 -w0 studiplan-release.jks > keystore.b64
# macOS
base64 -i studiplan-release.jks -o keystore.b64
```

```powershell
# Windows (PowerShell)
[Convert]::ToBase64String([IO.File]::ReadAllBytes("studiplan-release.jks")) | Set-Content -NoNewline keystore.b64
```

### 3. Secrets eintragen

GitHub → Repo → **Settings → Secrets and variables → Actions → New
repository secret**, für jedes Secret aus der Tabelle. Oder mit der GitHub-CLI:

```bash
gh secret set KEYSTORE_BASE64 < keystore.b64
gh secret set KEYSTORE_PASSWORD      # fragt den Wert ab
gh secret set KEY_ALIAS
gh secret set KEY_PASSWORD           # nur falls abweichend
```

Danach `keystore.b64` löschen.

Fehlt ein Pflicht-Secret, bricht der Release-Job sofort mit der Meldung
„Signaturschlüssel fehlt“ ab und nennt die fehlenden Namen. Passt das
Passwort oder der Alias nicht, bricht er ebenfalls mit klarer Meldung ab. Nach
dem Build prüft er, dass die APK wirklich mit diesem Schlüssel signiert ist.

### Warum Forks nie an die Secrets kommen

- PRs laufen über `pull_request`, nicht `pull_request_target`. GitHub gibt
  Läufen aus Forks dabei weder Secrets noch Schreibrechte.
- Der einzige Workflow, der die Signatur-Secrets liest, startet nur bei
  einem Tag-Push – Tags kann nur pushen, wer Schreibrechte am Repo hat.
- Die Secrets werden nur einzelnen Schritten übergeben, der Keystore liegt
  außerhalb des Checkouts und wird am Ende gelöscht.

Empfohlen unter **Settings → Actions → General**:
- *Workflow permissions*: **Read repository contents and packages
  permissions** (die Workflows fordern Schreibrechte selbst an, wo nötig).
- *Fork pull request workflows from outside collaborators*: **Require
  approval for first-time contributors** (oder strenger).

## Release erstellen

```bash
git switch main && git pull
git tag v1.2.0
git push origin v1.2.0
```

- `versionName` = Tag ohne `v` (`1.2.0`), `versionCode` = Anzahl der Commits
  bis zum Tag. Die Zahl wächst mit jedem Commit auf `main` und setzt die
  Nummerierung der früheren Builds fort (Google Play verlangt steigende
  `versionCode`s).
- Ein Tag mit Zusatz (`v1.2.0-beta.1`) wird als Vorab-Release markiert.
- Die Versionshinweise listen alle Commits (ohne Merge-Commits) seit dem
  vorigen `v*`-Tag.
- Anhänge: `studiplan-vX.Y.Z.apk` (direkt installierbar),
  `studiplan-vX.Y.Z.aab` (für Google Play), `SHA256SUMS.txt`.

Den Upload zu Google Play macht der Workflow nicht; die AAB aus dem Release
in der Play Console hochladen.

## Branch-Schutz für `main`

GitHub → **Settings → Branches → Add branch ruleset** (oder *Branch
protection rule*) für `main`:

- *Require a pull request before merging*
- *Require status checks to pass* mit diesen Pflicht-Checks (aus `ci.yml`;
  sie erscheinen in der Auswahl, sobald sie einmal gelaufen sind):
  - `Flutter analyze + test`
  - `Build Android APK (debug)`
  - `Build Linux`
  - `Build Windows`
  - `Web lint + build`
- *Require branches to be up to date before merging* (empfohlen)
- *Block force pushes*

`ci.yml` hat bewusst keine Pfadfilter: Ein Pflicht-Check, der wegen eines
Pfadfilters nicht startet, ließe PRs sonst ewig warten.

## Abhängigkeiten (Dependabot)

`.github/dependabot.yml` öffnet wöchentlich (montags) PRs für

- Dart/Flutter-Pakete (`pub`, Verzeichnis `flutter_app/`) – Minor- und
  Patch-Updates gebündelt,
- GitHub Actions (Workflows und `.github/actions/setup-flutter`), gebündelt.

Alle Actions sind auf Commit-SHAs festgelegt (Versionsnummer als Kommentar);
Dependabot aktualisiert beides. Die CI prüft jeden dieser PRs.
