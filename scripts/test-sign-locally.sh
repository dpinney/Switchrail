#!/bin/bash
# Exercise real code signing in a disposable macOS runner keychain. Do not use
# the operator's Applications folder, signing identities, or settings.
set -euo pipefail
source "$(dirname "$0")/sign-locally.sh"
[[ "$(uname -s)" == Darwin ]] || fail "This check requires macOS."
archive="${1:-dist/Switchrail.zip}"
[[ -f "$archive" || "$archive" == --probe ]] || fail "Build and zip the ad hoc app first."
root="$(mktemp -d "${TMPDIR:-/tmp}/switchrail-sign-test.XXXXXXXX")"
root="$(cd "$root" && pwd -P)"
test_keychain="$root/isolated.keychain-db"
test_password="$(openssl rand -hex 32)"
original_keychains=()
while IFS= read -r path; do
    [[ -n "$path" ]] && original_keychains+=("$path")
done < <(security list-keychains -d user | sed -En 's/^[[:space:]]*"(.*)"$/\1/p')
[[ ${#original_keychains[@]} -gt 0 ]] || fail "Could not save the runner's keychain search list."
trap 'security list-keychains -d user -s "${original_keychains[@]}"; security delete-keychain "$test_keychain" >/dev/null 2>&1 || true; rm -rf "$root"' EXIT
security create-keychain -p "$test_password" "$test_keychain"
security list-keychains -d user -s "$test_keychain" "${original_keychains[@]}"
security unlock-keychain -p "$test_password" "$test_keychain"

# Restrict this noninteractive CI authorization to the brand new test key.
security() {
    command security "$@" || return 1
    if [[ "$1" == -qi ]]; then
        echo "Configuring the throwaway CI signing key." >&2
        command security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
            -k "$test_password" "$test_keychain" >/dev/null || return 1
        command security find-identity -p codesigning | grep -F '"Switchrail Local Signing"' >/dev/null \
            || fail "Runner did not discover the throwaway signing identity."
        echo "Confirmed the runner can locate the throwaway signing key." >&2
    fi
}
if [[ "$archive" == --probe ]]; then
    echo 'int main(void) {return 0;}' | xcrun clang -x c - -o "$root/Switchrail"
    fingerprint="$(create_identity "$test_keychain")"
    signing_choices "$test_keychain" | grep -F "$fingerprint " >/dev/null
    echo "Checking local signing on a clean executable."
    codesign --verbose=3 --force --sign "$fingerprint" --keychain "$test_keychain" \
        --identifier com.dpinney.Switchrail "$root/Switchrail"
    rule="$(requirement "$root/Switchrail")"
    verify_signer "$root/Switchrail" "$fingerprint" "$rule"
    echo "Verified a dedicated Keychain identity."
    exit 0
fi
apps="$root/Test Applications"
state="$root/Signing Settings"
target="$apps/Switchrail.app"
ditto -x -k "$archive" "$apps"
digest() { shasum -a 256 "$1" | cut -d' ' -f1; }
code_hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
run_installer() {
    install_switchrail "$archive" "$1" "$apps" "$state" "$test_keychain"
}
run_installer "$(digest "$archive")" <<<create
first_dr="$(requirement "$target")"
first_hash="$(code_hash "$target")"
[[ -n "$first_dr" && -n "$first_hash" ]]
unzip -tq "$state"/Backup.*/Switchrail.zip >/dev/null
cp "$state/identity" "$root/first-pin"

# Change a signed resource so the second build must have a different CDHash.
ditto -x -k "$archive" "$root/rebuild"
second="$root/rebuild/Switchrail.app"
plutil -replace CFBundleVersion -string 90001234 "$second/Contents/Info.plist"
codesign --force --sign - "$second"
archive="$root/rebuild/Switchrail.zip"
ditto -c -k --keepParent "$second" "$archive"
expected="$(digest "$archive")"
run_installer "$expected" <<<""
second_hash="$(code_hash "$target")"
[[ -n "$second_hash" && "$first_hash" != "$second_hash" && "$first_dr" == "$(requirement "$target")" ]]
cmp "$state/identity" "$root/first-pin"

# Keep errexit active within each failing install, even in negative tests.
expect_failure() {
    local status
    set +e
    (set -e; run_installer "$1" <<<"")
    status=$?
    set -e
    [[ "$status" != 0 && "$(code_hash "$target")" == "$second_hash" ]] || fail "Unsafe replacement."
    verify_bundle "$target"
}
expect_failure "$(printf '%064d' 0)"
printf '%040d\n%s\n' 0 "$first_dr" > "$state/identity"
expect_failure "$expected"
cp "$root/first-pin" "$state/identity"
mv() {
    if [[ "$1" == */new/Switchrail.app && "$2" == "$target" ]]; then
        touch "$root/tested-rollback"
        return 1
    fi
    command mv "$@"
}
expect_failure "$expected"
[[ -f "$root/tested-rollback" ]]
echo "Verified stable signing across distinct builds, package mismatch, changed identity and install rollback."
