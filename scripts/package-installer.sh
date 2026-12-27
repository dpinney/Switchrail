#!/bin/bash
# Keep the original signed bundle inside an intact ZIP, including framework symlinks.
set -euo pipefail
cd "$(dirname "$0")/.."
staging="$(mktemp -d "${TMPDIR:-/tmp}/switchrail-package.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
folder="$staging/Install Switchrail"
mkdir "$folder"
ditto dist/Switchrail.zip "$folder/Switchrail.zip"
digest="$(shasum -a 256 "$folder/Switchrail.zip" | cut -d' ' -f1)"
[[ "$digest" =~ ^[[:xdigit:]]{64}$ ]]
sed "s/@SWITCHRAIL_ZIP_SHA256@/$digest/g" scripts/sign-locally.sh > "$folder/Install-Switchrail.command"
chmod 755 "$folder/Install-Switchrail.command"
bash -n "$folder/Install-Switchrail.command"
cat > "$folder/Read Me.txt" <<'TEXT'
Switchrail for macOS

1. Quit Switchrail from its menu bar icon. Keep the inner Switchrail.zip closed.
2. Double-click Install-Switchrail.command. On the first install, type create and press Return
   for a local signing key. If you already have a signing identity, you can pick it by number.
3. Open Switchrail in Applications. Check the permission shown in Settings → General.
   You may need to grant access once when switching from an ad hoc build.

Updates
If you already installed Switchrail with this installer, press Return to reuse your key.
Future updates from dpinney/Switchrail on GitHub install automatically when idle.
Use Settings → Updates for manual checks or to turn this off. Keep the saved key
and the app in /Applications. macOS may ask to let codesign use your key.
Installing the inner ZIP directly would replace your local signature.

Local signing keeps the private key in your login Keychain. The installer verifies
the archive and signer, keeps a backup, and leaves Gatekeeper and privacy settings
alone. This package is not notarized by Apple. Only use installers you trust.

Source and help
https://github.com/dpinney/Switchrail
TEXT
ditto -c -k --keepParent "$folder" dist/Switchrail-Installer.zip
unzip -tq dist/Switchrail-Installer.zip
