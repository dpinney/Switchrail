#!/bin/bash
# Exercise a real NSApplication quit, helper survival, Launch Services reopen
# and startup acknowledgement. Keep the fixture, app and key in a disposable
# macOS runner. Never modify /Applications or use an operator's signing key.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
export NSUnbufferedIO=YES
export SHRINK_FIXTURE="$RUNNER_TEMP/SwitchrailFocusFixture"
xcrun swiftc -parse-as-library scripts/FocusFixture.swift -o "$SHRINK_FIXTURE"
if ! dist/Switchrail.app/Contents/MacOS/Switchrail --check-shrink-104; then
    echo "Relaunching the disposable window test to capture the abort point"
    xcrun lldb --batch -o 'run' -k 'thread backtrace' -- dist/Switchrail.app/Contents/MacOS/Switchrail --check-shrink-104 || true
    sleep 5
    python3 - <<'DIAG'
from pathlib import Path
import json
for p in (Path.home()/'Library/Logs/DiagnosticReports').glob('Switchrail*.ips'):
    r = json.loads(p.read_text().split('\n',1)[1])
    print(p.name,r.get('exception'),r.get('termination'),r.get('asi'))
    for t in r.get('threads',[]):
        if not t.get('triggered'): continue
        print(t.get('name',''),t.get('queue',''))
        for f in t.get('frames',[])[:36]:
            print(r['usedImages'][f['imageIndex']].get('name'), f.get('symbol'), f.get('symbolLocation'))
DIAG
    exit 1
fi
source "$(dirname "$0")/test-sign-locally.sh" dist/Switchrail.zip
unset -f open sleep

# Reuse only the runner's isolated key and the tested framework layout.
# The production coordinator has no test mode, path override or arbitrary URL.
fixture="$root/Fixture"
apps="$fixture/Applications"
state="$fixture/Library/Application Support/Switchrail/Local Signing"
target="$apps/Switchrail.app"
mkdir -p "$apps"
ditto -x -k dist/Switchrail.zip "$fixture/build"
bundle="$fixture/build/Switchrail.app"
sed -e '/^import OpenContextsCore$/d' \
    -e "s|/Applications/Switchrail.app|$target|g" \
    -e "s|FileManager.default.homeDirectoryForCurrentUser|URL(fileURLWithPath: \"$fixture\")|g" \
    -e 's/task.standardError = FileHandle.nullDevice/task.standardError = FileHandle.standardError/' \
    -e 's|20_000_000_000|2_000_000_000|' \
    -e '/for try await line in output.fileHandleForReading.bytes.lines {/a\
                NSLog("Helper output: %@", line)
' \
    Sources/OpenContexts/SwitchrailUpdater.swift > "$fixture/Coordinator.swift"
# Keep the runner's real HOME so macOS codesign uses its normal Keychain
# search list. Redirect only the app's two state paths into the disposable fixture.
sed -e "s|/Applications|$apps|g" \
    -e "s|\$HOME/Library/Application Support/Switchrail/Local Signing|$state|g" \
    -e "s|\$HOME/Library/Keychains/login.keychain-db|$test_keychain|g" \
    -e '/if \[\[ "\${1:-}" == --update \]\]; then/a\
        echo "Running $0 under $PPID, expected $6" >&2\
        ps -p "$PPID" -o pid,comm >&2\
        pgrep -a -x -u "$UID" Switchrail >&2 || true
' \
    scripts/sign-locally.sh > "$bundle/Contents/Resources/update-locally.sh"
cp scripts/RestartFixture.swift "$fixture/"
xcrun swiftc -parse-as-library "$fixture/Coordinator.swift" "$fixture/RestartFixture.swift" \
    -o "$bundle/Contents/MacOS/Switchrail"

package_fixture() {
    plutil -replace CFBundleShortVersionString -string "$1" "$bundle/Contents/Info.plist"
    codesign --force --sign - "$bundle"
    ditto -c -k --keepParent "$bundle" "$fixture/$1.zip"
}
package_fixture 1.0.3
package_fixture 1.0.4
install_switchrail "$fixture/1.0.3.zip" "$(digest "$fixture/1.0.3.zip")" "$apps" "$state" "$test_keychain" <<<"1"
cp "$state/identity" "$fixture/before"
"$target/Contents/MacOS/Switchrail" &
first_pid=$!
for ((i=0; i<120; i++)); do
    if [[ ! -f "$fixture/started" && -e "$fixture/failed" ]]; then fail "Coordinator refused the update."; fi
    [[ ! -f "$state/update-failed" ]] || fail "Relaunch failed."
    if [[ -e "$fixture/started" && -z "$(find "$apps" -name '.Switchrail.*' -print -quit)" ]]; then
        wait "$first_pid"
        cmp "$state/identity" "$fixture/before"
        verify_bundle "$target"
        verify_signer "$target" "$(head -1 "$fixture/before")" "$(tail -1 "$fixture/before")"
        [[ -f "$state/Previous-Update.zip" && "$(app_version "$target")" == 1.0.4 ]]
        echo "Verified the real Swift / Bash handoff, local signing, restart and launch acknowledgement."
        exit 0
    fi
    sleep 1
done
fail "Timed out waiting for the real application restart."
