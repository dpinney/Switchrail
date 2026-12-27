# Standalone Mac archive

Open `Distribution/Switchrail.xcodeproj` in Xcode 16 or later. Select the Switchrail scheme, a paid team and a generic Mac destination. Archive with automatic signing. For Xcode Cloud choose a manual macOS Archive action and the Notarize post-action for direct distribution. The post-clone script reads the repository VERSION and Apple's team ID. For local builds set DEVELOPMENT_TEAM and, when needed, MARKETING_VERSION in the ignored `Distribution/Local.xcconfig`.

This target builds the same app sources, core library and login-item code with a hardened runtime. It reads the five localizations from the app bundle. It omits the unused Sparkle framework and the helper that re-signs downloads with an installation-specific key. The standard SwiftPM builds remain unchanged.

Keep these standalone archives away from the current automatic update feed. They share an app identifier with installed copies. Test on a separate Mac or test user. A production rollout needs an updater that verifies a Developer ID signature and notarization without changing that signature.

To check a build before distribution, run `bash Distribution/check-archive.sh /path/to/Switchrail.xcarchive`. Set CHECK_UI=1 on a disposable Mac with a desktop session for the panel checks. The archive check permits an ad hoc test signature. For distribution also verify the exported app with codesign, stapler and Gatekeeper.
