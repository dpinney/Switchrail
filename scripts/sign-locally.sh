#!/bin/bash
# Package as Install-Switchrail.command beside Switchrail.zip, substituting the
# archive SHA-256 below. Use only on Macs where you trust the package source.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
umask 077

fail() { echo "Switchrail: $*" >&2; exit 1; }

# A fresh Mac needs no developer account or Xcode. Only encrypted, temporary
# key material is staged. The Keychain import disallows subsequent key export.
create_identity() (
    set -e
    set +x
    local keychain="$1" password
    [[ "$keychain" != *[\\\"$'\n'$'\r']* ]] || fail "Unsupported keychain path."
    private="$(mktemp -d "${TMPDIR:-/tmp}/Switchrail-key.XXXXXXXX")"
    trap 'rm -rf "$private"' EXIT
    cd "$private"
    cat > certificate.conf <<'CONFIG'
[req]
prompt = no
distinguished_name = name
x509_extensions = signing
[name]
CN = Switchrail Local Signing
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
CONFIG
    password="$(openssl rand -hex 32)"
    openssl req -new -newkey rsa:3072 -x509 -sha256 -days 3650 -config certificate.conf \
        -keyout signing.pem -out signing.crt -passout stdin <<<"$password" 2>/dev/null \
        || fail "Couldn't generate the local certificate."
    openssl pkcs12 -export -name "Switchrail Local Signing" -inkey signing.pem -in signing.crt \
        -passin fd:3 -passout fd:4 3<<<"$password" 4<<<"$password" -out signing.p12
    # Feed the temporary import password over stdin, never through process arguments.
    echo "Saving the Switchrail signing key in Keychain." >&2
    printf 'import signing.p12 -f pkcs12 -k "%s" -P %s -x -T /usr/bin/codesign\n' \
        "$keychain" "$password" | security -qi >/dev/null || fail "The Keychain import failed."
    openssl x509 -in signing.crt -noout -sha1 -fingerprint | cut -d= -f2 | tr -d ':'
)

signing_choices() {
    security find-identity -v -p codesigning "$1" |
        sed -En 's/^[[:space:]]*[0-9]+\) ([[:xdigit:]]{40}) "((Apple Development|Developer ID Application): [^"]+)".*$/\1 \2/p'
    # A locally issued certificate is deliberately not a system trust anchor.
    security find-identity -p codesigning "$1" |
        sed -En 's/^[[:space:]]*[0-9]+\) ([[:xdigit:]]{40}) "(Switchrail Local Signing)".*$/\1 \2/p' | sort -u
}

verify_bundle() {
    local app="$1" plist="$1/Contents/Info.plist"
    [[ -d "$app" && ! -L "$app" && -x "$app/Contents/MacOS/Switchrail" ]] || fail "Invalid app at $app."
    [[ "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" == com.dpinney.Switchrail &&
       "$(plutil -extract CFBundleExecutable raw -o - "$plist")" == Switchrail ]] || fail "Unexpected app identity."
    codesign --verify --strict --deep --all-architectures "$app"
    codesign -dv "$app" 2>&1 | grep -Fx 'Identifier=com.dpinney.Switchrail' >/dev/null || fail "Unexpected signing identifier."
}

is_adhoc() { codesign -dv "$1" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null; }

requirement() { codesign -dr - "$1" 2>&1 | sed -n 's/^.*designated => //p'; }

verify_signer() {
    codesign --verify --all-architectures --strict \
        -R="identifier \"com.dpinney.Switchrail\" and certificate leaf = H\"$2\"" "$1"
    [[ "$(requirement "$1")" == "$3" ]] || fail "The designated requirement changed. Keeping the original app."
}

sign_bundle() {
    local app="$1" framework="$1/Contents/Frameworks/Sparkle.framework"
    local version="$framework/Versions/B"
    # Recheck the exact fingerprint before allowing codesign to access the key.
    signing_choices "$3" | grep -F "$2 " >/dev/null || fail "The selected signing identity is unavailable."
    echo "Signing Switchrail and its helper tools."
    local args=(--force --sign "$2" --keychain "$3")
    if [[ "$4" == 'Developer ID Application:'* ]]; then args+=(--options runtime --timestamp); fi
    # Sign nested code inside out, matching build-app.sh.
    codesign "${args[@]}" "$version/XPCServices/Installer.xpc"
    codesign "${args[@]}" --preserve-metadata=entitlements "$version/XPCServices/Downloader.xpc"
    codesign "${args[@]}" "$version/Autoupdate"
    codesign "${args[@]}" "$version/Updater.app"
    codesign "${args[@]}" "$framework"
    codesign "${args[@]}" "$app"
}

require_quit() {
    if pgrep -x -u "$UID" Switchrail >/dev/null; then
        fail "Quit Switchrail from its menu bar icon and try again."
    fi
}

install_switchrail() (
    local archive="$1" expected="$2" applications="$3" state="$4" keychain="$5"
    local pin="$state/identity" app original
    local choice choices identity name previous='' dr version backup='' count=0
    # On errexit Bash unwinds function locals before running the subshell EXIT trap.
    # Keep rollback paths in the subshell scope.
    destination="$applications/Switchrail.app"
    installed=''
    [[ "$EUID" != 0 ]] || fail "Run this installer as your own user."
    [[ "$expected" =~ ^[[:xdigit:]]{64}$ && -f "$archive" && ! -L "$archive" ]] || fail "Missing the matching Switchrail.zip."
    [[ -w "$applications" && ! -L "$applications" ]] || fail "You need write access to $applications."
    [[ -f "$keychain" ]] || fail "Unlock your login keychain and try again."
    require_quit
    stage="$(mktemp -d "$applications/.Switchrail.XXXXXXXX")"
    app="$stage/new/Switchrail.app"
    old="$stage/original/Switchrail.app"
    trap '
        if [[ -d "$old" && -z "$installed" ]]; then
            if [[ -e "$destination" || -L "$destination" ]] || ! mv "$old" "$destination"; then
                echo "The original app is safe at $old." >&2
                exit 1
            fi
        fi
        rm -rf "$stage"
    ' EXIT
    trap 'exit 1' INT TERM HUP
    # Hash the same private copy we extract. Keep all Gatekeeper metadata intact.
    ditto "$archive" "$stage/Switchrail.zip"
    [[ "$(shasum -a 256 "$stage/Switchrail.zip" | cut -d' ' -f1)" == "$expected" ]] || fail "The ZIP does not match this installer."
    ditto -x -k "$stage/Switchrail.zip" "$stage/new"
    verify_bundle "$app"
    is_adhoc "$app" || fail "Expected an ad hoc build."
    version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Invalid Switchrail version."
    [[ ! -L "$destination" && ! -L "$state" && ! -L "$pin" ]] || fail "Unexpected symbolic link."
    mkdir -p "$state"
    [[ -O "$state" ]] || fail "The signing settings belong to another user."
    if [[ -e "$pin" ]]; then
        [[ -f "$pin" && -O "$pin" ]] || fail "Invalid signing settings."
        { IFS= read -r identity && IFS= read -r previous; } < "$pin" || fail "Incomplete signing settings."
        [[ "$identity" =~ ^[[:xdigit:]]{40}$ && -n "$previous" ]] || fail "Invalid signing settings."
    fi
    if [[ -e "$destination" ]]; then
        [[ -O "$destination" ]] || fail "The existing app belongs to another user."
        verify_bundle "$destination"
        if ! is_adhoc "$destination"; then
            [[ -n "$previous" ]] || fail "This app is already signed by another installer. Keeping it."
            verify_signer "$destination" "$identity" "$previous"
        fi
        original="$(stat -f '%d:%i' "$destination")"
    else
        original=''
    fi

    echo "Install Switchrail $version in $applications with a consistent signature on this Mac."
    echo "Only proceed if you trust this download. Local signing does not provide Apple notarization."
    choices="$(signing_choices "$keychain")"
    if [[ -n "$previous" ]]; then
        name="$(printf '%s\n' "$choices" | sed -n "s/^$identity //p")"
        [[ -n "$name" ]] || fail "Saved signing certificate $identity unavailable. No replacement key was created."
        echo "Using $name."
        read -r -p "Press Return to install or type q to cancel. " choice
        [[ -z "$choice" ]] || fail "Cancelled."
    else
        while read -r hash label; do
            [[ -n "$hash" ]] || continue
            ((count += 1))
            printf '  %d. %s (%s)\n' "$count" "$label" "${hash:0:8}"
        done <<<"$choices"
        if [[ "$choices" != *'Switchrail Local Signing'* ]]; then
            echo "Type create to generate a dedicated, non-exportable signing key in your login keychain."
            echo "It stays on this Mac. macOS may ask to allow codesign to use it."
        fi
        read -r -p "Choose an identity by number or type create to install. Return cancels. " choice
        if [[ "$choice" == create && "$choices" != *'Switchrail Local Signing'* ]]; then
            identity="$(create_identity "$keychain")"
            name='Switchrail Local Signing'
        elif [[ "$choice" =~ ^[1-9][0-9]{0,3}$ && "$choice" -le "$count" ]]; then
            read -r identity name <<<"$(printf '%s\n' "$choices" | sed -n "${choice}p")"
        else
            fail "Cancelled."
        fi
        [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || fail "Couldn't identify the signing certificate."
    fi

    sign_bundle "$app" "$identity" "$keychain" "$name"
    verify_bundle "$app"
    dr="$(requirement "$app")"
    [[ "$dr" == *com.dpinney.Switchrail* && "$dr" != *cdhash* &&
        ( "$dr" == *anchor* || "$dr" == *certificate* ) ]] || fail "No stable designated requirement."
    verify_signer "$app" "$identity" "${previous:-$dr}"
    if [[ -z "$previous" ]]; then
        printf '%s\n%s\n' "$identity" "$dr" > "$stage/pin"
        mv -n "$stage/pin" "$pin"
        [[ ! -e "$stage/pin" ]] || fail "Another installer saved an identity. Try again."
    fi

    if [[ -n "$original" ]]; then
        backup="$(mktemp -d "$state/Backup.XXXXXXXX")/Switchrail.zip"
        ditto -c -k --keepParent "$destination" "$backup"
        unzip -tq "$backup" >/dev/null
        echo "Previous app saved to $backup"
        mkdir "$stage/original"
        require_quit
        [[ ! -L "$destination" && "$(stat -f '%d:%i' "$destination")" == "$original" ]] || fail "The existing app changed."
        mv "$destination" "$old"
    fi
    [[ ! -e "$destination" && ! -L "$destination" ]] || fail "Another install appeared."
    mv "$app" "$destination"
    installed=yes
    echo "Installed $destination. Open it from Applications."
    if [[ -z "$previous" ]]; then
        echo "On first use, allow this copy of Switchrail in System Settings > Privacy & Security > Accessibility."
    fi
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    [[ "$(uname -s)" == Darwin ]] || fail "Run this installer on macOS."
    install_switchrail "$(cd "$(dirname "$0")" && pwd)/Switchrail.zip" '@SWITCHRAIL_ZIP_SHA256@' \
        /Applications "$HOME/Library/Application Support/Switchrail/Local Signing" "$HOME/Library/Keychains/login.keychain-db"
fi
