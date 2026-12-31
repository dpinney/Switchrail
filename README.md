**English** | [简体中文](README.zh-CN.md)

<h1 align="center"><img src="assets/AppIcon.png" alt="Switchrail icon" width="48" height="48" align="absbottom"> Switchrail — Free, open-source Mac window switcher</h1>

Switchrail is a free, open-source window switcher for macOS. No account or subscription is required. **Switch Bar** lists windows at the screen edge. **Switch Rail** opens the same windows with `⌘Tab`. They share groups, pins and saved order. You can choose how each looks and behaves.

[Download the Mac installer](https://github.com/dpinney/Switchrail/releases/latest/download/Switchrail-Installer.zip) · [Original Open Contexts project](https://github.com/zshnb/open-contexts)

## One window list, two views

Press **⌘Tab** and keep holding **⌘**. Tab cycles through windows. Release ⌘ to switch. Press **P** to pin, **M** to minimize, **H / L** to tile or **?** for help. After a pin, move or window adjustment, release ⌘ to dismiss the list or press Tab to keep switching. **⌘W** asks the selected window to close.

The solid vermilion highlight marks the keyboard selection. A lighter tint and a short line mark the active window. Switchrail shows individual windows, including minimized and hidden ones, and reads app notification badges from the Dock when available.

**To search**, press **S** or **/** in Switch Rail. Release ⌘ and type an app name or window title. Return opens the match and Escape cancels.

**To shrink the active window**, press **⌃⌥⌘−** (Control, Option, Command and the minus key) directly in the app. Each press makes both dimensions about 10% smaller around the same center. For example, a 1,000 × 800 window becomes 900 × 720, then 810 × 648. Switchrail respects the app’s minimum size and keeps the window within the usable area of the display it overlaps most. Full-screen, minimized and fixed-size windows stay as they are.

### Settings

| Pane | What you can change |
| --- | --- |
| **General** | Open at login, the menu bar icon, Mission Control labels and language. Check permissions, restart shortcuts or report a bug on GitHub. |
| **Switch Bar** | Keep it visible, show it on hover or turn it off. Choose **One list** or **Grouped** and decide whether to show Ungrouped and the New Group button. |
| **Switch Rail** | Adjust width, zoom, centering, displays, desktops and group navigation for `⌘Tab`. |
| **Layout** | Preview the left, right and bottom edges, vertical alignment, and icons with or without titles. Adjust Switch Bar width when titles appear at the left or right. |
| **Shortcuts** | Set the shortcuts for switching windows, toggling group mode and shrinking the active window. |
| **Key Guide** | See which keys work in the current layout. The arrows follow the selected edge. |
| **Updates** | Check for updates or turn automatic installation on or off. |

**Width.** Go to **Settings → Switch Rail → Width** to choose 20–80% of the usable width of each display. The reset arrow restores 35%. Zoom defaults to 125%. Turn off **Center on screen** to use the edge set in **Layout**. Switch Bar has its own width of 94–376 points, with a default of 188.

**Window order.** Switch Bar starts in saved order. Switch Rail starts with the most recent window first. Dragging or pinning turns on saved order in the view you edited. Hiding pins or groups keeps the underlying data.

**App names.** Turn on **Show app names** in either pane for titles like *Field notes · Notes*. Narrow lists, previews and the bottom edge place the app name below the title. Names are on by default at the bottom and off at the sides. For an icons-only Switch Bar, first choose **Layout → Display → Icons and titles**.

**Mission Control.** In **Settings → General**, turn on **Show window titles, app names and icons**. Open Mission Control as usual. You can click through any label to choose the window underneath. Labels disappear when you leave, and work with “Group windows by application” off. In a stack, a window needs enough visible space for a label.

Labels are off by default. They use the existing Accessibility grant to read Mission Control and match its thumbnails with the on-screen window list. Switchrail leaves uncertain matches blank. Labels do not capture images or request Screen Recording.

**Previews.** On macOS 14 or later, choose **Snapshot** or **Live** separately in each pane and grant Screen Recording. Both default to **Off**. Snapshot refreshes when the list appears. Live keeps refreshing visible thumbnails and can use more energy. Switchrail keeps images in memory and clears them when the list hides. Each preview has a small app icon at the lower right. When a window cannot be captured, its icon appears alone. If you just granted access and still see icons, quit and reopen Switchrail.

**Bug reports.** Choose **Settings → General → Report a bug on GitHub**. On click, Switchrail checks whether this fork accepts issues. When it does, the form opens in your browser. You choose what to submit. The app sends no window titles, screenshots or diagnostics. If the issue tracker is unavailable, the link below the message opens this repository.

**Edges.** Choose **Layout → Vertical alignment → Bottom** for a corner target. The entire window row is clickable. To put a window at the corner, keep empty groups away from the end of the list. A visible Dock can reserve the corner. At the bottom edge, Switch Bar uses compact icons if titles no longer fit. Switch Rail keeps titles visible and scrolls to the selection.

**Editing in Switch Rail.** Right-click for **Pin** or **Move to Group**. To drag, use the unfiltered all-window list on your current desktop. Mouse editing keeps the list open when you release Command. Press Return to switch or Escape to dismiss. Edits take effect immediately.

## Switchrail in light and dark mode

<p>
  <img src="docs/screenshots/switchrail-sidebar-light.png" width="228" alt="Light Switch Bar with app names following the window titles and a pinned Terminal window">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/switchrail-switcher-dark.png" width="320" alt="Dark Switch Rail with an app icon on each preview, Field notes selected and Safari active">
</p>

The Mac is showing **Grid flexibility** in Safari. Releasing Command would open **Field notes** in Notes. Press M instead to minimize Notes and leave Safari active.

![Switch Bar at the bottom showing the shared Ungrouped heading and plus button, application names and an active window marker](docs/screenshots/switchrail-bottom-light.png)

These AppKit renders use sample titles, simulated window contents and a solid background. On macOS 26, Liquid Glass reflects the desktop behind it. Earlier versions use the system visual effect.

## Saved window groups

Keep related windows together even when they belong to different apps. In Switch Bar, click **＋** to create a group. Right-click a heading to rename or delete it. Drag a window or a group heading to change its position. Empty custom groups remain visible. Ungrouped hides when empty.

Switchrail restores the groups, order and pins of windows it can identify after a restart. It leaves app launching and desktop window positions to macOS. Closing the last window removes the app from the list.

### Looking for a Contexts or AltTab alternative?

Switchrail builds on [Open Contexts](https://github.com/zshnb/open-contexts) with saved order, pins and separate settings for the two views. Trackpad switching gestures are unsupported. See the [Mac window switcher comparison](https://opencontexts.app/compare/) for other options.

## Install Switchrail

Requires macOS 13 or later on Apple silicon or Intel. The [source build](#build-from-source) is also available.

1. Quit Switchrail and unzip [Switchrail-Installer.zip](https://github.com/dpinney/Switchrail/releases/latest/download/Switchrail-Installer.zip). Leave the inner **Switchrail.zip** closed beside the command file.
2. Double-click **Install-Switchrail.command**. If you installed 0.10 with this installer, press Return to reuse your key. On first use, type `create` to generate a dedicated signing identity or select an existing identity by number. macOS may ask for permission to use the key.
3. Open **Switchrail** in Applications. Check **Settings → General** for permission and shortcut status. You may need to approve the change from an ad hoc build once. **Show in Finder** identifies the running copy.

If you hide the menu bar icon, open Switchrail again from Applications or Spotlight to show Settings.

**Local signing.** The installer checks the packaged archive against its embedded SHA-256 and saves the previous app under `~/Library/Application Support/Switchrail/Local Signing/`. It keeps the dedicated private key in your login Keychain and records the certificate fingerprint and signing requirement separately. It stops if the saved signer is missing or the requirement changes. A Mac change, lost key, certificate change or privacy reset may require a new grant. Local signing does not provide Apple notarization. Gatekeeper can still block the download. Only use installers from sources you trust.

**Permission names.** Look in Privacy & Security for **Accessibility** through macOS 26, **Device Control and Data Access** on 27.0–27.2, or **System & App Protection Override** on 27.3 and later. Follow the name shown by macOS. If offered a choice of apps, start with the apps you want to switch. Limited access may also limit global shortcuts. Switchrail does not need Full Disk Access. See [Apple’s permission guide](https://support.apple.com/en-us/149699) for the scope of each option.

### Automatic updates

Starting with 0.11, the locally installed app checks [the stable channel](updates/stable.json) at startup and daily. **Settings → Updates** lets you turn it off or check now. A manual check asks before installing. If an update is waiting, choose **Install and Restart** to apply it now. An automatic restart waits for 30 seconds without keyboard or mouse activity, closed settings, no active switch or edit, and a successful save of pending group changes.

Switchrail trusts the maintainers of **dpinney/Switchrail** and GitHub. A release must match the checked-in version, size, SHA-256, source commit and successful Mac build. The app checks the digest recorded in that run against the downloaded ZIP. An ordinary push, release upload or upstream Sparkle update cannot select a new version on its own. The app never sends your signing key, window titles or screenshots to the update service.

The installed helper verifies the bundle identity, signs the new copy in a staging folder and checks the pinned certificate and designated requirement. It leaves the current app running if preparation fails. After a clean quit, the helper swaps apps and waits for the new version to acknowledge startup. If launch fails and the new process is gone, it restores and reopens the previous version. It will not replace a running process or silently retry a rolled-back release.

Keep Switchrail at `/Applications/Switchrail.app`. The saved key must be available in your login Keychain and your account needs write access to Applications. The most recent automatic backup is `~/Library/Application Support/Switchrail/Local Signing/Previous-Update.zip`. If you need it, quit Switchrail, unzip that backup and restore the signed app to Applications. Keep the signing settings and key. Use **Settings → Updates** to check again.

## Use Switch Bar from the keyboard

Start with **⌘Tab** or the current-app shortcut. Keep holding the modifier for commands. Press **Return** before releasing it to keep the selected window highlighted and continue with single keys. This reveals group headings, pins and the create button even when Switch Bar is hidden. On another desktop, Return switches to the window instead. The menu bar’s **Focus Switch Bar** item opens the same controls on the display under the pointer. Press `Esc` to leave.

A custom group shortcut takes priority while switching. In the search field, an unmodified letter still types text.

| Command | Left or right | Bottom |
| --- | --- | --- |
| Select a row | ↑ ↓ | ← → |
| Jump between groups | ← → | ↑ ↓ |
| Reorder a window or group | ⌥↑ ⌥↓ | ⌥← ⌥→ |
| Move a window between groups | ⌥← ⌥→ | ⌥↑ ⌥↓ |

- **J / K** select the next or previous item. **S** starts a search. The slash key works too while cycling.
- **H / L** tile the selected window to the left or right half of its own display. **C** centers it. These commands respect the menu bar and Dock.
- **M / U** minimize or restore. **Z / F** toggle native zoom or full screen. Some apps restrict these commands.
- **N**, **G** and **R** work while holding the modifier in Switch Rail or on their own in Switch Bar. **R** while cycling renames the selected window’s group.
- While cycling, **Tab** and **Shift–Tab** select windows. After keeping the panel open they jump between group headings. **Home** and **End** select the first or last item.
- **Space** activates the selection. **Return** also activates it once the panel is held open. On a group, this opens its most recent window on the current desktop.
- **P** pins or unpins a window. Moving or pinning a window enables saved order in the view you edited. To reorder with Option and the arrow keys, use the all-window list on the current desktop.
- **⌘N** requests New Window in the selected app when available. **⌘W** asks the app to close the selected window, so it can still prompt to save changes.
- **⌘G** creates a group. **⇧⌘G** creates one containing the selected window. Select a group heading to rename it with **⌘R** or delete it with **⌘⌫** or **⌘W**. Deletion asks for confirmation and moves the windows to Ungrouped. They stay open.
- **?** shows the commands for the current layout.

## If Command–Tab does not show Switch Rail

1. Open two windows. Hold **Command**, tap **Tab** and keep holding **Command** to see the list. Release it to switch.
2. Choose **Show Switch Rail** from Switchrail’s menu bar icon. This opens a list that stays open until you select a window or cancel. If it works, check **Settings → Shortcuts → All windows** and quit any other app that takes over the shortcut.
3. In **Settings → General**, check the permission and shortcut status. If Apple’s app switcher appears, check the running copy with **Show in Finder**, approve Switchrail using the steps above and click **Restart Shortcuts**. If needed, quit and reopen Switchrail. Only previews need Screen Recording permission.

## Switch Rail tips

- **Current app.** Press `Command + backtick` to cycle through windows in the current app. Hold Shift to reverse direction with either shortcut. Switch Rail works even with Switch Bar off.
- **Groups.** Press ← or → to enter the highlighted window’s group. Tab and Shift–Tab cycle within it. ← and → change groups. Shift–← or Shift–→ returns to all windows. At the bottom edge, use ↑ and ↓ instead. Change **Enable groups** and **Start in group mode** in **Settings → Switch Rail**.
- **Search.** Combine an app and a title with spaces, such as `chr context`. Matching ignores case. Clearing the query restores the list. Chinese names and titles also match toneless pinyin, such as `weixin` for 微信. The field accepts Unicode text typed directly from the keyboard. Input-method composition is unavailable.
- **Displays and desktops.** **Show on** defaults to all displays. Choose the primary display or the display with the focused window to limit it to one. **Show windows from all desktops** puts the current desktop first, then groups other windows by desktop.
- **Shortcuts.** In **Settings → Shortcuts**, click a shortcut and press a combination using Command, Option or Control and a key. Esc cancels recording. **Restore defaults** restores ⌘Tab, Command + backtick, the group arrows and ⌃⌥⌘−.
- **Shrink Active Window.** Click the shortcut to change it, or the × beside it to turn it off. If an existing Switchrail shortcut conflicts with the default, the existing shortcut wins and Shrink Active Window starts off. The command stays inactive while switching, searching or editing in Switch Bar.

## Build from source

Requires macOS 13 or later and Xcode Command Line Tools with Swift 5.9 support.

If you do not have an Apple developer certificate, build with ad-hoc signing:

```sh
git clone https://github.com/dpinney/Switchrail.git
cd Switchrail
swift test
SIGNING_MODE=adhoc ./scripts/build-app.sh
dist/Switchrail.app/Contents/MacOS/Switchrail --self-check
dist/Switchrail.app/Contents/MacOS/Switchrail --ui-self-check
open dist/Switchrail.app
```

The build script verifies that the signed identifier is `com.dpinney.Switchrail` and that the app name and executable are both `Switchrail`. To regenerate the icon from the SVG sources, run `bash scripts/render-icons.sh` on a Mac with Inkscape on your PATH.

`--ui-self-check` requires a logged-in graphical session. It briefly displays Switch Bar and Switch Rail and checks the Settings panes without requesting Accessibility permission or installing global keyboard shortcuts.

By default, `./scripts/build-app.sh` uses the sole Apple Development certificate in your keychain. If you have multiple certificates, set `CODE_SIGN_IDENTITY` to a certificate SHA-1 or full name. A stable development signature can reduce lost Accessibility permissions after rebuilding. Apple Development signing is still different from the Developer ID signing and Apple notarization needed for public distribution.

## Data

Switchrail uses its own bundle ID, `com.dpinney.Switchrail`. On first launch it imports existing view and shortcut preferences from `local.opencontexts.app`. If no Switchrail layout exists, it validates and copies `~/Library/Application Support/OpenContexts/groups.json`, including saved group order and pins. The old data stays intact.

Switchrail saves its layout here.

```text
~/Library/Application Support/Switchrail/groups.json
```

The app first matches windows by app identifier and document URL, falling back to the title when there is no document URL. Windows with neither a title nor a document URL, and records in “Ungrouped” with ambiguous matches, can still be displayed and dragged during the current run but are not saved in the history. Historical positions of matchable windows in custom groups are retained. Changing a window title while the app runs does not regroup it. Stale records for closed windows that cannot be restored are removed automatically.

**Recovery.** If group data is unreadable, window switching stays available and edits are blocked to protect the original file. Restore a valid copy or repair access, then choose **Retry** in Settings. A write error keeps your latest edits in memory. Use **Save a Copy…** with a new filename to export the edits, or to preserve the original bytes of a damaged but readable file. Quit retries pending saves and warns before discarding unsaved changes. Changes to the title of a grouped or pinned window are saved after a short delay and flushed on quit.

## Development and contributions

### Development plan

**Stable release.** [Switchrail 1.0.4](https://github.com/dpinney/Switchrail/releases/tag/switchrail-v1.0.4) adds Shrink Active Window and carries forward the Switch Bar and Switch Rail settings from the 1.0.3 direct installer. Versions 1.0.1 through 1.0.3 can update through the [stable channel](updates/stable.json). The [live updater check](https://github.com/dpinney/Switchrail/actions/runs/52445120651) verified the public download, signature and installer helper on macOS.

**Verification.** The [release build](https://github.com/dpinney/Switchrail/actions/runs/52443593159) produced an Intel and Apple silicon app and passed signing, restart and rollback checks. Two-app tests on [macOS 15](https://github.com/dpinney/Switchrail/actions/runs/52443005630) and [macOS 26](https://github.com/dpinney/Switchrail/actions/runs/52444593137) used Accessibility to shrink the focused window from 600 × 400 to its 470 × 260 minimum. The center stayed within one point. Rapid presses after a focus change affected only the second window.

**Mission Control labels.** The separate 1.0.5 candidate adds one opt-in setting. [Native tests](https://github.com/dpinney/Switchrail/actions/runs/52446604050) on macOS 15 (Intel) and 26 (Apple silicon) covered duplicate titles, TextEdit, grouping on and off, Escape, App Exposé, selecting through a label and switching between two Spaces. The Dock’s Accessibility identifiers can change across system updates. If the expected view or an unambiguous frame is missing, hide the label. Verify simultaneous physical displays with different scaling in addition to the layout tests.

**Follow-up checks.** Try repeated presses in apps with minimum sizes or text grids, especially across physical displays with different scaling. Check saved shortcuts, groups, ⌘Tab, search and previews after an upgrade. Enable Issues on this fork and verify **General → Report a bug on GitHub** opens the Switchrail form.

**Scope.** Keep [1.0.5](https://github.com/dpinney/Switchrail/pull/7) focused on Mission Control labels. Leave corner placement and native tiling to macOS. Keep the existing half-screen and center commands. Revisit [Rectangle](https://rectangleapp.com/) only for recurring needs that macOS and Switchrail still leave unmet.

<details>
<summary>Publishing a stable Switchrail update</summary>

1. Bump `VERSION` to a higher three-part version. Push the reviewed change to `main`. [Mac app checks](.github/workflows/mac-checks.yml) builds a universal binary, runs the tests and exercises Keychain signing, cancellation and rollback. Only the publish job has write access. It creates a new `switchrail-vX.Y.Z` release once, then downloads both ZIPs again and checks their hashes.
2. Review the release commit and the completed Actions run before promotion. Check that the release’s `stable.json` records that commit, run ID, version, payload byte count and the SHA-256 in the successful `Release <sha256>` job name. Do not replace an existing release.
3. Commit the reviewed file as [updates/stable.json](updates/stable.json) on `main`. The [public update test](.github/workflows/update-smoke.yml) exercises discovery and download with no GitHub credentials, validates the bundle signature and compares the packaged helper with the exact source commit. Keep the referenced release, tag and workflow run available.

</details>

<details>
<summary>Separate tag-based DMG workflow</summary>

Pushing a `v*` tag triggers GitHub Actions to build a Universal DMG and publish the DMG, `SHA256SUMS.txt`, `appcast.xml` with an EdDSA signature for the DMG, and a matching Markdown release notes file to GitHub Releases. The notes are extracted from the current version in `CHANGELOG.md`. This fork does not start Sparkle or install from the original project’s appcast. The pipeline validates the release notes link and uploads every artifact before making the release public.

Developer ID mode enables signing and Apple notarization by default. It requires `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_TEAM_ID`, and `APPLE_APP_SPECIFIC_PASSWORD`. Fixed self-signed mode signs every version with the same certificate named `OpenContexts Release Signing`: Base64-encode the P12 file containing its private key into the GitHub Actions secret `OPENCONTEXTS_CERTIFICATE_P12_BASE64`, put its export password in `OPENCONTEXTS_CERTIFICATE_PASSWORD`, and set the repository variable `RELEASE_SIGNING_MODE` to `self-signed`. To build locally, run `SIGNING_MODE=self-signed CODE_SIGN_IDENTITY=<certificate SHA-1> ./scripts/build-app.sh release`. Back up this certificate and its private key securely; replacing it changes the app's code identity and may require Accessibility permission again.

All three modes require the GitHub Actions secret `SPARKLE_ED_PRIVATE_KEY`, whose private key must match the public key in `config/sparkle-public-key.txt`. The current release validation supports only a Base64-encoded 32-byte seed exported in the new Sparkle `generate_keys` format, not the older 96-byte key. The pipeline stops if required credentials are missing; it does not silently downgrade signing. Increment `VERSION` before a release.

Without Apple distribution credentials, you can set the repository variable `RELEASE_SIGNING_MODE` to `self-signed`. This mode still produces EdDSA-signed updates, but it is not notarized by Apple and Gatekeeper may prevent it from opening. Switching from an older ad-hoc signed version to the fixed certificate may require granting Accessibility permission once again. Later versions can retain a stable code identity as long as they use the same certificate, app identifier, and installation path. Apple does not recommend publicly distributing apps with self-signed certificates. Set the variable to `adhoc` for internal testing, though each update may require permission again. Remove the variable or set it to `developer-id` to restore the Developer ID release process.

</details>

### Previous checks

- **1.0.2 icon.** [Compare the violet arrows with 1.0.1 at Dock sizes](docs/screenshots/switchrail-icon-sizes.png). The [macOS 26 check](https://github.com/dpinney/Switchrail/actions/runs/52370832872) verified all ten packaged icon sizes and launched the app.
- **Switch Rail width.** [Compare 1.0.1 with 20%, 35% and 60% widths](docs/screenshots/switchrail-width.png). At 125% zoom on a 1,920-point display, all four sample titles fit at 35%. The [macOS 15 check](https://github.com/dpinney/Switchrail/actions/runs/52372425128) used simulated shortcut input and sample images.

## License

This project is licensed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0), which permits commercial use, modification, and distribution subject to its terms.
