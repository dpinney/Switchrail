**English** | [简体中文](README.zh-CN.md)

<h1 align="center"><img src="assets/AppIcon.png" alt="Switchrail icon" width="48" height="48" align="absbottom"> Switchrail — Free, open-source Mac window switcher</h1>

Switchrail is a **free, open-source window switcher for macOS** with app-name and window-title search, a persistent app bar, and saved window groups. Use `⌘Tab` to switch between individual windows, organize them by task in the sidebar, and customize your keyboard shortcuts. All features are included, with no account or subscription.

[Download the Mac installer](https://github.com/dpinney/Switchrail/releases/latest/download/Switchrail-Installer.zip) · [Original Open Contexts project](https://github.com/zshnb/open-contexts)

## In this fork

**Press ⌘Tab and keep holding ⌘.** Tab cycles through windows. Release ⌘ to switch. To act on the highlighted window, press **P** to pin, **M** to minimize, **H / L** to tile or **?** for help. Release ⌘ after a pin, move or window adjustment to dismiss the list. Press Tab again before releasing to switch to another window.

The solid vermilion highlight shows the keyboard target. A light tint and short marker identify the current window. Hover adds neutral shading. Full rows remain clickable, including the clear space around each highlight.

**To search, press S or / first.** You can then release ⌘ and type any name, including letters used for commands. Return opens a match and Escape cancels. While cycling, **⌘W asks the selected window to close**. This is a change from the automatic type-to-filter behavior before 0.12.

**Switcher width.** Go to **Settings → Sidebar → Quick Switch → Switcher width** to give long window titles more room in `⌘Tab`. Choose 20–80% of each display’s usable width. The reset arrow restores 35%. On narrow screens the switcher keeps enough room for search. This setting leaves the edge sidebar’s width alone.

In **Settings → Sidebar → Quick Switch**, choose whether to center the sidebar and set the zoom to 100%, 125% or 150%. The default is centered at 125%. Escape restores your edge placement, size and visibility. A bottom bar stays horizontal.

Choose **Settings → Sidebar Layout** to place the sidebar on the left, right or bottom. The sidebar lists windows and their groups. Closing an app’s last window removes its last row.

**Settings → Sidebar Shortcuts** shows the commands for your current layout. Choose **Shortcuts** to record the shortcuts that open the switcher.

Use **Settings → Sidebar** to customize quick switching separately from the regular sidebar. Both use the same windows, pins and groups.

| Setting | At the edge | Quick Switch |
| --- | --- | --- |
| Window order | Saved order by default | Most recent first by default |
| Groups | Show sections or one continuous list | Enable group navigation and optionally start inside the current group |
| Pins | Show or hide pin icons | Show or hide pin icons |
| Show app names | After the window title | After the window title |
| Previews | Off, Snapshot or Live | Off, Snapshot or Live |

**Show app names.** Turn this on in **Settings → Sidebar** for either view to see *Field notes · Notes*. The app name moves below the title in narrow lists, preview rows and the bottom bar. It defaults to on for the bottom bar and off for sidebars. For an icons-only sidebar, first choose **Sidebar Layout → Display → Icons and titles**. App names work without Screen Recording.

**Fast edge switching.** For a reliable corner target, choose a left or right sidebar and **Settings → Sidebar Layout → Vertical alignment → Bottom**. New installations default to bottom alignment. Each window owns the full width of its row, including the margin around the highlight. The plus shares the Ungrouped heading. When that heading is hidden or empty, the button moves to the beginning. The last item reaches the usable edge. A visible Dock can reserve that space. To keep a real window last, avoid trailing empty groups.

**Bottom bar.** Click anywhere along the full height of a tile. Short titles leave more room for long titles. The edge bar switches to compact icons when titles no longer fit. In `⌘Tab`, titles stay visible and the bar scrolls to the selection. Scroll with the mouse wheel or trackpad to reach overflow. The sidebar uses native Liquid Glass on macOS 26 with the current SDK and falls back to the system visual effect on older versions.

**Arrange once.** Right-click a window to pin it in its group. Drag a window to change its position. Either action enables saved order in the view you edited. A view set to most recent first continues to follow recency. Hiding pin icons or group headings keeps the underlying data. Restoring a pin after relaunch depends on identifying the same window again.

**Editing in the switcher.** Open the switcher with `⌘Tab`. Right-click a row for **Pin** or **Move to Group**. Drag in the unfiltered list on your current desktop. A filtered search, current-app list or multi-desktop list protects the unseen order. Mouse editing keeps the panel open when you release Command. Press Return to switch or Escape to dismiss. Edits take effect immediately. Clicking outside any switcher session cancels it. An unmodified letter bound to group mode acts as text in persistent search, where the arrow keys control groups.

**Previews** are off by default. On macOS 14 or later, open **Settings → Sidebar**. In the **Previews** row, set **Quick Switch** to **Snapshot** or **Live** and grant Screen Recording to Switchrail. Use **At the edge** separately for the regular sidebar. If you just granted access and still see icons, quit and reopen Switchrail.

Quick Switch uses smaller thumbnails in both modes to leave more space for titles. Snapshot refreshes when the panel appears or you start a new switch. Live keeps refreshing visible thumbnails and can use more energy. The selected window gets priority. Switchrail keeps images in memory on this Mac and clears them when the panel hides. A small app icon sits at the lower right of each preview. When macOS cannot capture a window, the icon appears on its own.

## Switch between windows on Mac

- **Select a window directly.** macOS `⌘Tab` switches between apps; Switchrail lists individual windows in most recently used order, including multiple windows from the same app.
- **Keep windows within reach.** Place the app bar on the left, right, or bottom edge of the screen, always visible or revealed when the pointer reaches the edge.
- **Organize windows by task.** Create groups for coding, research, or chat. Drag windows into groups, pin their order, and retain your groups after restarting the app.

## Switchrail in light and dark mode

<p>
  <img src="docs/screenshots/switchrail-sidebar-light.png" width="228" alt="Light sidebar with app names following the window titles and a pinned Terminal window">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/switchrail-switcher-dark.png" width="320" alt="Dark switcher with an app icon on each preview, Field notes selected and Safari active">
</p>

The Mac is showing **Grid flexibility** in Safari. Releasing Command would open **Field notes** in Notes. Press M instead to minimize Notes and leave Safari active.

![Bottom bar showing the shared Ungrouped heading and plus button, application names and an active window marker](docs/screenshots/switchrail-bottom-light.png)

These AppKit renders use sample titles, simulated window contents and a solid background. The glass on your Mac reflects the desktop behind it.

## Mac window switcher features

| Feature | How it works |
| --- | --- |
| Window switching | Displays and switches individual windows rather than apps, and tracks most recently used (MRU) order |
| Screen edge sidebar | Supports the left, right, or bottom edge; always visible, shown on hover, or off; left and right sidebars can align to the top, center, or bottom; optionally shows icons alone or icons with titles |
| Keyboard switcher | Defaults to `⌘Tab` for all windows and `Command + backtick` for the current app; both shortcuts are customizable in Settings; supports Shift for reverse switching, arrow keys, `Esc`, and releasing a shortcut modifier to confirm |
| All desktops | Enable Settings → General → Show windows from all desktops to group the switcher by desktop. Current desktops appear first in recent order; other desktops follow in desktop order, with windows sorted by app and title |
| Switcher display | Choose in Settings → General whether the window switcher appears on all displays, only on the primary display, or on the display with the focused window. All displays is the default |
| Menu bar icon | Hide the icon in Settings → General. While it is hidden, open Switchrail again from Applications or Spotlight to show Settings |
| Open at login | Turn on Settings → General → Open at login. A checkmark confirms macOS has enabled it. If prompted, click Open Login Items to approve Switchrail in System Settings. |
| Keyboard commands | While holding the switcher modifier, press `?` for help or Return to keep the sidebar open for group editing. `Esc` dismisses the panel. |
| Window search | Press `S` or `/` in the switcher, release the modifier and type an app name or title. Press Return to open the selected result. |
| Search shortcut | Enable and customize the optional `⌥Space` shortcut in Settings → Shortcuts to start a search directly. |
| Active window highlight | Marks the active window with a tint and a short line. A solid vermilion highlight shows the keyboard selection. |
| Window activation | Attempts to restore minimized or hidden windows when activated |
| Window information | Displays app icons, window titles, and notification badges readable from the system Dock |
| Native macOS app | Built with Swift, AppKit and SwiftUI. Automatic updates with local signing. |

### Saved window groups

Keep related windows together in the sidebar, even when they belong to different apps:

- Create, rename, and delete groups; drag windows or groups to reorder them.
- Right-click a window and select “Pin” to keep it at its current position in the group during automatic updates; drag it to change that position.
- Restore group names and order after a restart, along with the group, order, and sidebar position of windows that can be matched.

Saved groups organize the window list; they do not reopen apps or restore desktop window sizes and positions.

### Looking for a Contexts or AltTab alternative?

Switchrail recreates the app bar and window switcher experience of [Contexts](https://contexts.co/) and adds saved custom window groups. It is worth considering if you want a free, open-source tool with a compact window title list and a persistent sidebar.

Switchrail currently does not support trackpad switching gestures. Full-screen behavior still needs verification in more real-world environments. See the [Mac window switcher comparison](https://opencontexts.app/compare/) to choose a tool that fits your workflow.

## Install Switchrail

Requires macOS 13 or later on Apple silicon or Intel. The [source build](#build-from-source) is also available.

1. Quit Switchrail and unzip [Switchrail-Installer.zip](https://github.com/dpinney/Switchrail/releases/latest/download/Switchrail-Installer.zip). Leave the inner **Switchrail.zip** closed beside the command file.
2. Double-click **Install-Switchrail.command**. If you installed 0.10 with this installer, press Return to reuse your key. On first use, type `create` to generate a dedicated signing identity or select an existing identity by number. macOS may ask for permission to use the key.
3. Open **Switchrail** in Applications. Check **Settings → General** for permission and shortcut status. You may need to approve the change from an ad hoc build once. **Show in Finder** identifies the running copy.

**Local signing.** The installer checks the packaged archive against its embedded SHA-256 and saves the previous app under `~/Library/Application Support/Switchrail/Local Signing/`. It keeps the dedicated private key in your login Keychain and records the certificate fingerprint and signing requirement separately. It stops if the saved signer is missing or the requirement changes. A Mac change, lost key, certificate change or privacy reset may require a new grant. Local signing does not provide Apple notarization. Gatekeeper can still block the download. Only use installers from sources you trust.

**Permission names.** Look in Privacy & Security for **Accessibility** through macOS 26, **Device Control and Data Access** on 27.0–27.2, or **System & App Protection Override** on 27.3 and later. Follow the name shown by macOS. If offered a choice of apps, start with the apps you want to switch. Limited access may also limit global shortcuts. Switchrail does not need Full Disk Access. See [Apple’s permission guide](https://support.apple.com/en-us/149699) for the scope of each option.

### Automatic updates

Starting with 0.11, the locally installed app checks [the stable channel](updates/stable.json) at startup and daily. **Settings → Updates** lets you turn it off or check now. A manual check asks before installing. If an update is waiting, choose **Install and Restart** to apply it now. An automatic restart waits for 30 seconds without keyboard or mouse activity, closed settings, no active switch or edit, and a successful save of pending group changes.

Switchrail trusts the maintainers of **dpinney/Switchrail** and GitHub. A release must match the checked-in version, size, SHA-256, source commit and successful Mac build. The app checks the digest recorded in that run against the downloaded ZIP. An ordinary push, release upload or upstream Sparkle update cannot select a new version on its own. The app never sends your signing key, window titles or screenshots to the update service.

The installed helper verifies the bundle identity, signs the new copy in a staging folder and checks the pinned certificate and designated requirement. It leaves the current app running if preparation fails. After a clean quit, the helper swaps apps and waits for the new version to acknowledge startup. If launch fails and the new process is gone, it restores and reopens the previous version. It will not replace a running process or silently retry a rolled-back release.

Keep Switchrail at `/Applications/Switchrail.app`. The saved key must be available in your login Keychain and your account needs write access to Applications. The most recent automatic backup is `~/Library/Application Support/Switchrail/Local Signing/Previous-Update.zip`. If you need it, quit Switchrail, unzip that backup and restore the signed app to Applications. Keep the signing settings and key. Use **Settings → Updates** to check again.

## Use the sidebar from the keyboard

Start with **⌘Tab** or the current-app shortcut. Keep holding the modifier for commands. Press **Return** before releasing it to keep the selected window highlighted and continue with single keys. This reveals group headings, pins and the create button even on a hidden sidebar. On another desktop, Return switches to the window instead. The menu bar’s **Focus Sidebar** item opens the same controls on the display under the pointer. Press `Esc` to leave.

The separate sidebar focus shortcut was retired in 0.12. Your old binding is free to use elsewhere. A custom group shortcut takes priority during a held switch.

| Command | Left or right sidebar | Bottom bar |
| --- | --- | --- |
| Select a row | ↑ ↓ | ← → |
| Jump between groups | ← → | ↑ ↓ |
| Reorder a window or group | ⌥↑ ⌥↓ | ⌥← ⌥→ |
| Move a window between groups | ⌥← ⌥→ | ⌥↑ ⌥↓ |

- **J / K** select the next or previous item. **S** starts a search. The slash key works too while cycling.
- **H / L** tile the selected window to the left or right half of its own display. **C** centers it. These commands respect the menu bar and Dock.
- **M / U** minimize or restore. **Z / F** toggle native zoom or full screen. Some apps restrict these commands.
- **N**, **G** and **R** work with the switcher modifier or on their own after you keep the sidebar open. **R** while cycling renames the selected window’s group.
- While cycling, **Tab** and **Shift–Tab** select windows. After keeping the panel open they jump between group headings. **Home** and **End** select the first or last item.
- **Space** activates the selection. **Return** also activates it once the panel is held open. On a group, this opens its most recent window on the current desktop.
- **P** pins or unpins a window. Moving or pinning a window enables saved order in the view you edited. To reorder with Option and the arrow keys, use the all-window list on the current desktop.
- **⌘N** requests New Window in the selected app when available. **⌘W** asks the app to close the selected window, so it can still prompt to save changes.
- **⌘G** creates a group. **⇧⌘G** creates one containing the selected window. Select a group heading to rename it with **⌘R** or delete it with **⌘⌫** or **⌘W**. Deletion asks for confirmation and moves the windows to Ungrouped. They stay open.
- **?** shows the commands for the current layout.

## If Command–Tab does not show the switcher

1. Open two windows. Hold **Command**, tap **Tab** and keep holding **Command** to see the list. Release it to switch.
2. Choose **Show Window Switcher** from Switchrail’s menu bar icon. This opens a list that stays open until you select a window or cancel. If it works, check **Settings → Shortcuts → All windows** and quit any other app that takes over the shortcut.
3. In **Settings → General**, check the permission and shortcut status. If Apple’s app switcher appears, check the running copy with **Show in Finder**, approve Switchrail using the steps above and click **Restart Shortcuts**. If needed, quit and reopen Switchrail. Only previews need Screen Recording permission.

## Usage

- `⌘Tab`: Open the switcher for all windows. Press `Tab` again to move forward or `⇧Tab` to move backward. The arrows follow the bar’s orientation.
- `Command + backtick`: Open the switcher for windows of the current app.
- Group mode: On the bottom bar, swap the horizontal and vertical arrows below. With the switcher open, press `←` or `→` to enter the highlighted window’s group. Keep holding the opening modifier. `Tab` and `⇧Tab` cycle within the group, `←` and `→` switch groups, and `⇧←` or `⇧→` returns to all windows. In Settings, choose the default view under Sidebar or record a single shortcut for entering and leaving group mode under Shortcuts.
  Turn off **Groups** in the Quick Switch column of Sidebar to disable group mode while keeping sidebar groups.
- Search: Open the switcher, press **S**, release the modifier, type an app name or window title, then press Return to switch. Matching ignores case and uses contiguous text. Combine terms with spaces, such as `chr context`. `Backspace` deletes characters. Clearing the query restores the list. When there are no matches, Return closes the list. Search accepts Unicode text delivered directly by the keyboard, including accented letters. A full input-method composition window is unavailable. Chinese names and titles also match full toneless pinyin, such as `weixin` or `weix` for 微信.
- `Esc`: Cancel switching. After cycling, release a modifier key of the shortcut to activate the selected window (`⌘` by default).
- Custom shortcuts: Click either shortcut in Settings, then press a combination using Command, Option, or Control and a key. Shift is reserved for reverse switching; Esc cancels recording. Changes take effect immediately and persist after restarting. “Restore defaults” restores `⌘Tab` and `Command + backtick`.
- `＋` in the sidebar: Create a group.
- Right-click a group title: Rename or delete the group.
- Drag a window to move it into a group or change its order; drag a group title to reorder groups.
- Group visibility: Hide Ungrouped and its windows or the New Group button in settings. Ungrouped hides automatically when empty; custom empty groups remain. Hiding does not delete groups or windows.
- Menu bar settings: Place the sidebar on the left, right, or bottom, and choose always visible, show on hover, or off. Left and right sidebars support top, center, and bottom alignment. The keyboard switcher stays available while the sidebar is off; reopen settings from the menu bar to enable it. Settings persist across restarts.
- Display options: Show app icons only, or icons and window titles. The bottom bar automatically compacts and scrolls when needed.
- Sidebar width: Drag the slider in settings to resize left and right sidebars with titles from 94 to 376 points (default: 188). Changes apply immediately and persist across restarts. Bottom and icons-only layouts keep their existing widths.

When testing, first quit other tools that take over `⌘Tab` to avoid global shortcut conflicts.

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

`--ui-self-check` requires a logged-in graphical session. It briefly creates and closes the sidebar and switcher without requesting Accessibility permission or installing global keyboard shortcuts.

By default, `./scripts/build-app.sh` uses the sole Apple Development certificate in your keychain. If you have multiple certificates, set `CODE_SIGN_IDENTITY` to a certificate SHA-1 or full name. A stable development signature can reduce lost Accessibility permissions after rebuilding. Apple Development signing is still different from the Developer ID signing and Apple notarization needed for public distribution.

## Data

Switchrail 0.9.1 uses its own bundle ID, `com.dpinney.Switchrail`. On first launch it imports existing view and shortcut preferences from `local.opencontexts.app`. If no Switchrail layout exists, it validates and copies `~/Library/Application Support/OpenContexts/groups.json`, including saved group order and pins. The old data stays intact.

Switchrail saves its layout here.

```text
~/Library/Application Support/Switchrail/groups.json
```

The app first matches windows by app identifier and document URL, falling back to the title when there is no document URL. Windows with neither a title nor a document URL, and records in “Ungrouped” with ambiguous matches, can still be displayed and dragged during the current run but are not saved in the history. Historical positions of matchable windows in custom groups are retained. Changing a window title while the app runs does not regroup it. Stale records for closed windows that cannot be restored are removed automatically.

**Recovery.** If group data is unreadable, window switching stays available and edits are blocked to protect the original file. Restore a valid copy or repair access, then choose **Retry** in Settings. A write error keeps your latest edits in memory. Use **Save a Copy…** with a new filename to export the edits, or to preserve the original bytes of a damaged but readable file. Quit retries pending saves and warns before discarding unsaved changes. Changes to the title of a grouped or pinned window are saved after a short delay and flushed on quit.

## Development and contributions

### Development plan

**Status.** [1.0.2](https://github.com/dpinney/Switchrail/releases/tag/switchrail-v1.0.2) is the stable release. The 1.0.3 candidate separates Switch Bar and Switch Rail, adds visual layout and grouping controls, and retires the global search shortcut. Feature work is paused here.

**Before release.** Enable Issues on this fork and verify **General → Report a bug on GitHub** opens the Switchrail form. Check an upgrade from 1.0.2 on a Mac with saved groups, custom keys and previews. Confirm physical ⌘Tab, search, Escape and screen capture across displays, Spaces and full-screen windows.

**When development resumes.** Compare [Rectangle](https://rectangleapp.com/) with current macOS tiling and Switchrail’s existing halves and centering commands. Prioritize only the missing layouts or shortcuts that solve a recurring need.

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
