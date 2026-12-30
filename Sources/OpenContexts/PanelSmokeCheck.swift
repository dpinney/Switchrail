import AppKit
import OpenContextsCore
import QuartzCore

@MainActor
enum PanelSmokeCheck {
    static func run() -> Bool {
        NSLog("Starting AppKit checks")
        _ = NSApplication.shared
        guard SidebarKey.selfCheck(), WindowCommand.selfCheck(), NewWindowCommand.selfCheck() else { return fail("sidebar command routing") }
        guard SwitchrailIcon.selfCheck() else { return fail("invalid app or menu bar icon") }
        guard WindowService.focusSelfCheck() else { return fail("focused window changes were not published") }
        guard WindowService.closingSelfCheck() else { return fail("window close affected another window") }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return false }
        NSLog("Checking Shrink Active Window with ordinary AppKit windows")
        guard checkWindowShrink(on: screen) else { return fail("window shrink, minimum size or focus isolation") }
        NSLog("Checking shortcut presentation")
        if let reason = AppController.shortcutPresentationFailure() { return fail(reason) }
        guard SidebarWidthSlider.selfCheck() else { return fail("sidebar width slider mismatch") }
        guard SettingsView.selfCheck() else { return fail("settings page layout mismatch") }

        NSLog("Checking sidebar actions")
        var windowMoves: [(String, String, String?)] = []
        var groupMoves: [(String, String?)] = []
        var closedWindowIDs: [String] = []
        var delayCloseProbes = false
        var deferredProbes: [(Bool) -> Void] = []
        let sidebar = SidebarPanel(
            screen: screen,
            onActivate: { _ in },
            canCloseWindow: { id, completion in
                if delayCloseProbes { deferredProbes.append(completion) }
                else { completion(id != "smoke-2") }
            },
            onCloseWindow: { closedWindowIDs.append($0) },
            windowPinPosition: { $0 == "smoke-1" ? 1 : nil },
            onTogglePin: { _ in },
            onMoveWindow: { id, groupID, beforeID, _ in windowMoves.append((id, groupID, beforeID)) },
            onMoveGroup: { groupMoves.append(($0, $1)) },
            onCreateGroup: { _ in },
            onRenameGroup: { _, _ in },
            onDeleteGroup: { _ in }
        )
        sidebar.smokeStopHoverPolling()
        let windows = (0..<200).map {
            WindowInfo(id: "smoke-\($0)", appID: "smoke", appName: "Smoke",
                       title: "Window \($0) " + String(repeating: "Long title ", count: 40),
                       processID: ProcessInfo.processInfo.processIdentifier)
        }
        let groups = [WindowGroup(id: GroupStore.ungroupedID, name: "未分组")]
        sidebar.update(groups: groups, windowsByGroup: [:], alwaysVisible: true, fullscreen: false,
                       showUngrouped: false, showCreateGroup: false)
        guard !sidebar.isVisible, sidebar.smokeRowOrder.isEmpty, sidebar.keyboardRows.isEmpty else {
            return fail("empty sidebar left a selectable row")
        }
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false, position: .bottom, itemDisplayMode: .icon)
        sidebar.contentView?.layoutSubtreeIfNeeded()
        guard sidebar.smokeEdgeTargetsAreValid, sidebar.smokeBottomItemsFit(windowCount: 1, maximumWindowWidth: 44) else {
            return fail("single window did not fit the bottom icon bar")
        }
        sidebar.smokeBeginDrag()
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false)
        sidebar.smokeEndDrag()
        guard sidebar.smokeRowOrder == ["g:\(GroupStore.ungroupedID)", "w:smoke-0"] else {
            return fail("unexpected rows after dragging a window")
        }
        let area = SidebarPanel.usableArea(frame: screen.frame, visible: screen.visibleFrame)
        let secondary = NSRect(x: -1440, y: -80, width: 1440, height: 900)
        let thinStrip = NSRect(x: -1439, y: -78, width: 1438, height: 870)
        let dock = NSRect(x: -1440, y: -15, width: 1440, height: 807)
        guard SidebarPanel.usableArea(frame: secondary, visible: thinStrip)
                == NSRect(x: -1440, y: -80, width: 1440, height: 872),
              SidebarPanel.usableArea(frame: secondary, visible: dock) == dock else {
            return fail("edge targets lost the screen edge or covered the Dock")
        }
        var measuredHeights: [Int: CGFloat] = [:]
        for count in [0, 1, 3] {
            sidebar.update(groups: groups,
                           windowsByGroup: [GroupStore.ungroupedID: Array(windows.prefix(count))],
                           alwaysVisible: true, fullscreen: false, position: .right)
            sidebar.contentView?.layoutSubtreeIfNeeded()
            measuredHeights[count] = sidebar.frame.height
            guard naturalHeightIsValid(sidebar, in: area), (count == 0 || sidebar.smokeRowsAreCompact),
                  sidebar.smokeRowHoverAppearanceIsValid, sidebar.smokePositionLayoutIsValid else {
                sidebar.close()
                return fail("sidebar natural height mismatch count=\(count): \(sidebar.smokeLayoutDescription)")
            }
        }
        guard let zeroHeight = measuredHeights[0], let oneHeight = measuredHeights[1],
              let threeHeight = measuredHeights[3], zeroHeight < oneHeight, oneHeight < threeHeight else {
            sidebar.close()
            return fail("sidebar natural heights did not grow: \(measuredHeights)")
        }
        for position in SidebarPosition.allCases {
            for displayMode in SidebarItemDisplayMode.allCases {
                sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: Array(windows.prefix(3))],
                               alwaysVisible: true, fullscreen: false, position: position,
                               itemDisplayMode: displayMode)
                guard sidebar.smokeKeyboardPresentationIsValid() else {
                    return fail("center/zoom failed \(position) \(displayMode) \(sidebar.smokeLayoutDescription)")
                }
                guard sidebar.smokeKeyboardFocusIsValid() else { return fail("keyboard navigation on \(position)") }
                guard sidebar.smokeEdgeTargetsAreValid, sidebar.smokeRowsAreCompact else {
                    sidebar.close()
                    return fail("edge click or header button missed in \(displayMode): \(sidebar.smokeLayoutDescription)")
                }
                sidebar.updateFocusedWindow(windows[0].id)
                let identity = sidebar.smokeWindowIdentity(windows[0].id)
                guard sidebar.smokeSelectedWindowIDs == [windows[0].id], sidebar.smokeRowHoverAppearanceIsValid else {
                    sidebar.close()
                    return fail("active sidebar window did not retain switcher styling after mouse exit")
                }
                sidebar.updateFocusedWindow(windows[1].id)
                guard sidebar.smokeSelectedWindowIDs == [windows[1].id], sidebar.smokeRowHoverAppearanceIsValid,
                      sidebar.smokeWindowIdentity(windows[0].id) == identity else {
                    sidebar.close()
                    return fail("sidebar focus change rebuilt rows or left stale highlighting")
                }
                sidebar.smokeBeginDrag()
                sidebar.updateFocusedWindow(windows[2].id)
                sidebar.smokeEndDrag()
                guard sidebar.smokeSelectedWindowIDs == [windows[2].id], sidebar.smokeRowHoverAppearanceIsValid else {
                    sidebar.close()
                    return fail("sidebar row rebuild lost active highlighting")
                }
                for focus in ["missing", nil] {
                    sidebar.updateFocusedWindow(focus)
                    guard sidebar.smokeSelectedWindowIDs.isEmpty, sidebar.smokeRowHoverAppearanceIsValid else {
                        sidebar.close()
                        return fail("sidebar retained an inactive window highlight")
                    }
                }
            }
        }
        for position in SidebarPosition.allCases {
            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: Array(windows.prefix(3))],
                           alwaysVisible: true, fullscreen: false, showCreateGroup: false,
                           position: position, showsHeaders: false, pins: [windows[0].id])
            guard sidebar.smokeRowOrder == ["w:smoke-0", "w:smoke-1", "w:smoke-2"],
                  !sidebar.smokeHasCreateGroupButton, sidebar.smokeEdgeTargetsAreValid else {
                return fail("flat sidebar added a header or lost its edge")
            }
            sidebar.smokeBeginDrag()
            sidebar.smokePreviewWindow(windows[2].id, at: sidebar.smokeRowCoordinates[0])
            guard sidebar.smokeRowOrder == ["w:smoke-2", "w:smoke-0", "w:smoke-1"] else {
                return fail("flat sidebar drag did not move the row")
            }
            sidebar.smokeEndDrag()
        }
        let visibilityGroups = groups + [WindowGroup(id: "empty-group", name: "Empty")]
        sidebar.update(groups: visibilityGroups, windowsByGroup: [:],
                       alwaysVisible: true, fullscreen: false)
        guard sidebar.smokeRowOrder == ["g:empty-group"], sidebar.smokeHasCreateGroupButton, sidebar.smokeEdgeTargetsAreValid else {
            sidebar.close()
            return fail("empty Ungrouped was not hidden or custom empty group was lost")
        }
        sidebar.update(groups: visibilityGroups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false, showUngrouped: false, showCreateGroup: false)
        guard sidebar.smokeRowOrder == ["g:empty-group"], !sidebar.smokeHasCreateGroupButton,
              abs(sidebar.smokeNaturalContentHeight - 32) < 1 else {
            sidebar.close()
            return fail("group visibility settings did not update rows and height")
        }
        sidebar.smokeBeginDrag()
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false)
        sidebar.smokeEndDrag()
        guard sidebar.smokeRowOrder == ["g:\(GroupStore.ungroupedID)", "w:\(windows[0].id)"],
              sidebar.smokeHasCreateGroupButton, sidebar.smokeEdgeTargetsAreValid else {
            sidebar.close()
            return fail("group visibility update during drag was not applied")
        }
        sidebar.update(groups: groups, windowsByGroup: [:], alwaysVisible: true, fullscreen: false,
                       showCreateGroup: false)
        var visibilityFrames = sidebar.smokeSidebarFrames
        sidebar.smokeUpdateHover(pointer: CGPoint(x: visibilityFrames.edge.midX, y: visibilityFrames.edge.midY), now: 0)
        sidebar.setShortcutExpanded(true)
        guard !sidebar.isVisible, sidebar.smokeRowOrder.isEmpty, !sidebar.isShortcutExpanded else {
            sidebar.close()
            return fail("empty sidebar retained a visible or hoverable panel")
        }
        guard sidebar.smokeEmptySearchIsValid() else { return fail("empty search failed to restore the sidebar") }
        for position in SidebarPosition.allCases {
            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                           alwaysVisible: true, fullscreen: false, position: position)
            guard sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar did not reappear when windows returned")
            }
            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                           alwaysVisible: true, fullscreen: true, enabled: false, position: position)
            visibilityFrames = sidebar.smokeSidebarFrames
            sidebar.smokeUpdateHover(pointer: CGPoint(x: visibilityFrames.edge.midX, y: visibilityFrames.edge.midY), now: 0)
            guard !sidebar.isVisible else {
                sidebar.close()
                return fail("disabled sidebar reappeared on hover")
            }
            for mode in SidebarVisibilityMode.allCases {
                for fullscreen in [false, true] {
                    sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                                   alwaysVisible: mode == .always, fullscreen: fullscreen,
                                   enabled: mode != .hidden, position: position)
                    sidebar.setShortcutExpanded(true)
                    sidebar.smokeStopHoverPolling()
                    let outside = CGPoint(x: screen.frame.maxX + 40, y: screen.frame.maxY + 40)
                    sidebar.smokeUpdateHover(pointer: outside, now: 1)
                    sidebar.smokeUpdateHover(pointer: outside, now: 5)
                    guard sidebar.isShortcutExpanded, sidebar.canDismissShortcut, sidebar.isVisible else {
                        sidebar.close()
                        return fail("shortcut sidebar did not stay visible: \(mode) \(position) \(fullscreen)")
                    }
                    sidebar.setShortcutExpanded(false)
                    guard !sidebar.isShortcutExpanded,
                          sidebar.isVisible == (mode == .always && !fullscreen) else {
                        sidebar.close()
                        return fail("shortcut sidebar did not restore its visibility setting")
                    }
                    sidebar.setShortcutExpanded(true)
                    sidebar.smokeStopHoverPolling()
                    let frames = sidebar.smokeSidebarFrames
                    sidebar.smokeUpdateHover(pointer: CGPoint(x: frames.expanded.midX, y: frames.expanded.midY), now: 6)
                    sidebar.smokeUpdateHover(pointer: outside, now: 7)
                    sidebar.smokeUpdateHover(pointer: outside, now: 7.13)
                    guard !sidebar.isShortcutExpanded,
                          sidebar.isVisible == (mode == .always && !fullscreen) else {
                        sidebar.close()
                        return fail("shortcut sidebar did not restore visibility after pointer exit")
                    }
                }
            }
        }
        for position in [SidebarPosition.left, .right] {
            for fullscreen in [false, true] {
                let alignmentArea = fullscreen ? screen.frame : area
                for count in [1, 200] {
                    for alignment in SidebarVerticalAlignment.allCases {
                        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: Array(windows.prefix(count))],
                                       alwaysVisible: !fullscreen, fullscreen: fullscreen,
                                       verticalAlignment: alignment, position: position)
                        let frames = sidebar.smokeSidebarFrames
                        let expectedY: CGFloat = switch alignment {
                        case .top: alignmentArea.maxY - frames.expanded.height
                        case .center: alignmentArea.midY - frames.expanded.height / 2
                        case .bottom: alignmentArea.minY
                        }
                        guard abs(frames.expanded.minY - expectedY) < 1,
                              abs(frames.edge.minY - expectedY) < 1,
                              frames.expanded.minY >= alignmentArea.minY - 1,
                              frames.expanded.maxY <= alignmentArea.maxY + 1 else {
                            sidebar.close()
                            return fail("sidebar vertical alignment mismatch")
                        }
                        sidebar.smokeUpdateHover(pointer: CGPoint(x: frames.edge.midX, y: frames.edge.midY), now: 0)
                        guard sidebar.isVisible, abs(sidebar.frame.minY - expectedY) < 1,
                              count > 1 || sidebar.smokeEdgeTargetsAreValid else {
                            sidebar.close()
                            return fail("aligned sidebar did not expand at its edge")
                        }
                        let outside = CGPoint(x: frames.expanded.midX, y: alignmentArea.maxY + 40)
                        sidebar.smokeUpdateHover(pointer: outside, now: 0.1)
                        sidebar.smokeUpdateHover(pointer: outside, now: 0.23)
                    }
                }
            }
        }
        sidebar.smokeStopHoverPolling()
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: Array(windows.prefix(3))],
                       alwaysVisible: true, fullscreen: false, position: .right)
        guard sidebar.smokeWindowMenusAreValid(windowIDs: Array(windows.prefix(3)).map(\.id),
                                            disabledID: windows[2].id) else {
            sidebar.close()
            return fail("sidebar window menus mismatch")
        }
        sidebar.smokeCloseMenuWindow(windows[1].id)
        sidebar.smokeCloseMenuWindow(windows[2].id)
        sidebar.smokeCloseMenuWindow("missing")
        guard closedWindowIDs == [windows[1].id] else {
            sidebar.close()
            return fail("sidebar close did not target the selected closable window")
        }

        delayCloseProbes = true
        guard let oldClose = sidebar.smokeCloseMenuWindow(windows[0].id),
              let currentClose = sidebar.smokeCloseMenuWindow(windows[0].id),
              deferredProbes.count == 2, closedWindowIDs == [windows[1].id] else {
            return fail("waiting for a close probe should leave the command disabled")
        }
        deferredProbes[0](true)
        guard !oldClose.isEnabled, !currentClose.isEnabled else { return fail("stale menu probe applied") }
        deferredProbes[1](true)
        guard currentClose.isEnabled else { return fail("active menu probe was discarded") }
        deferredProbes.removeAll()
        delayCloseProbes = false

        let menuGroup = WindowGroup(id: "menu-group", name: "Menu Group")
        for position in SidebarPosition.allCases {
            sidebar.update(groups: [menuGroup], windowsByGroup: [menuGroup.id: [windows[0]]],
                           alwaysVisible: false, fullscreen: false, position: position)
            for group in [false, true] {
                guard sidebar.smokeContextMenuKeepsExpanded(group: group) else {
                    sidebar.close()
                    return fail("sidebar context menu lifecycle mismatch: position=\(position.rawValue) group=\(group)")
                }
            }
        }

        for (value, text, diameter) in [
            ("1" as String?, "1", CGFloat(12)),
            ("•", "", CGFloat(7)),
            ("12", "12", CGFloat(15)),
            (nil, "", CGFloat(0)),
            ("•", "", CGFloat(7))
        ] {
            sidebar.updateBadges(value.map { ["smoke": $0] } ?? [:])
            sidebar.contentView?.layoutSubtreeIfNeeded()
            let valid = value == nil
                ? sidebar.smokeBadgesAreHidden
                : diameter == 7
                    ? sidebar.smokeDotBadgesAreValid
                    : sidebar.smokeBadgesAreValid(text: text, diameter: diameter)
            guard valid else {
                sidebar.close()
                return fail("sidebar badge renderer mismatch value=\(value ?? "nil") \(sidebar.smokeBadgeLayoutDescription)")
            }
        }

        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: windows],
                       alwaysVisible: true, fullscreen: false, position: .right)
        sidebar.contentView?.layoutSubtreeIfNeeded()
        guard abs(sidebar.frame.height - area.height) < 1, sidebar.smokeHasOverflow,
              sidebar.smokeVerticalScrollerIsEnabled, sidebar.smokeKeyboardFocusIsValid(),
              sidebar.smokeScrollLastWindowIntoView() else {
            sidebar.close()
            return fail("sidebar overflow mismatch: \(sidebar.smokeLayoutDescription) expectedArea=\(area)")
        }

        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false, position: .right)
        sidebar.contentView?.layoutSubtreeIfNeeded()
        guard abs(sidebar.frame.height - oneHeight) < 1 else {
            sidebar.close()
            return fail("sidebar did not shrink after overflow: one=\(oneHeight) \(sidebar.smokeLayoutDescription)")
        }

        for position in SidebarPosition.allCases {
            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                           alwaysVisible: false, fullscreen: false, position: position)
            var frames = sidebar.smokeSidebarFrames
            guard edgeFrame(sidebar.frame, in: area, position: position, width: 8),
                  (position == .bottom || abs(sidebar.frame.height - oneHeight) < 1), !sidebar.isVisible,
                  sidebar.smokeRoundedCornersAreValid else {
                sidebar.close()
                return fail("sidebar collapsed mismatch: \(sidebar.smokeLayoutDescription) expectedArea=\(area)")
            }
            let edgePoint = CGPoint(x: frames.edge.midX, y: frames.edge.midY)
            let insidePoint = CGPoint(x: frames.expanded.midX, y: frames.expanded.midY)
            let outsidePoint = CGPoint(x: frames.expanded.midX, y: frames.expanded.maxY + 40)
            sidebar.smokeUpdateHover(pointer: edgePoint, now: 0)
            let expandedCrossSize: CGFloat = position == .bottom ? 44 : 188
            guard edgeFrame(sidebar.frame, in: area, position: position, width: expandedCrossSize),
                  (position == .bottom || abs(sidebar.frame.height - oneHeight) < 1), sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar hover mismatch: \(sidebar.smokeLayoutDescription) expectedArea=\(area)")
            }
            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                           alwaysVisible: false, fullscreen: false, position: position)
            sidebar.smokeUpdateHover(pointer: insidePoint, now: 0.05)
            sidebar.smokeUpdateHover(pointer: outsidePoint, now: 0.1)
            guard edgeFrame(sidebar.frame, in: area, position: position, width: expandedCrossSize),
                  sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar collapsed before delay: \(sidebar.smokeLayoutDescription)")
            }
            sidebar.smokeUpdateHover(pointer: outsidePoint, now: 0.23)
            guard edgeFrame(sidebar.frame, in: area, position: position, width: 8),
                  !sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar did not collapse after leave: \(sidebar.smokeLayoutDescription)")
            }
            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                           alwaysVisible: false, fullscreen: false, position: position)
            guard !sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar refresh exposed collapsed panel: \(sidebar.smokeLayoutDescription)")
            }

            sidebar.smokeUpdateHover(pointer: edgePoint, now: 0.3)
            sidebar.smokeUpdateHover(pointer: outsidePoint, now: 0.4, dragging: true)
            guard edgeFrame(sidebar.frame, in: area, position: position, width: expandedCrossSize),
                  sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar collapsed during drag: \(sidebar.smokeLayoutDescription)")
            }
            sidebar.smokeUpdateHover(pointer: outsidePoint, now: 0.5, dragging: false)
            sidebar.smokeUpdateHover(pointer: outsidePoint, now: 0.63)
            guard edgeFrame(sidebar.frame, in: area, position: position, width: 8),
                  !sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar did not collapse after drag: \(sidebar.smokeLayoutDescription)")
            }

            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                           alwaysVisible: true, fullscreen: true, position: position)
            frames = sidebar.smokeSidebarFrames
            guard edgeFrame(sidebar.frame, in: screen.frame, position: position, width: 8),
                  !sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar fullscreen collapse mismatch: \(sidebar.smokeLayoutDescription) expectedArea=\(screen.frame)")
            }
            sidebar.smokeUpdateHover(pointer: CGPoint(x: frames.edge.midX, y: frames.edge.midY), now: 1)
            guard edgeFrame(sidebar.frame, in: screen.frame, position: position, width: expandedCrossSize),
                  sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar fullscreen hover mismatch: \(sidebar.smokeLayoutDescription) expectedArea=\(screen.frame)")
            }
            let fullscreenOutside = CGPoint(x: frames.expanded.midX, y: frames.expanded.maxY + 40)
            sidebar.smokeUpdateHover(pointer: fullscreenOutside, now: 1.1)
            sidebar.smokeUpdateHover(pointer: fullscreenOutside, now: 1.23)
            guard edgeFrame(sidebar.frame, in: screen.frame, position: position, width: 8),
                  !sidebar.isVisible else {
                sidebar.close()
                return fail("sidebar fullscreen did not collapse after leave: \(sidebar.smokeLayoutDescription)")
            }
        }

        for position in [SidebarPosition.left, .right] {
            for width in [CGFloat(AppSettings.sidebarWidthRange.lowerBound), 188,
                          CGFloat(AppSettings.sidebarWidthRange.upperBound)] {
                sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                               alwaysVisible: true, fullscreen: false, sidebarWidth: width, position: position)
                let rowIdentity = sidebar.smokeWindowIdentity(windows[0].id)
                let narrower = max(CGFloat(AppSettings.sidebarWidthRange.lowerBound), width - 10)
                sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                               alwaysVisible: true, fullscreen: false, sidebarWidth: narrower, position: position)
                guard edgeFrame(sidebar.frame, in: area, position: position, width: narrower),
                      sidebar.smokePositionLayoutIsValid,
                      sidebar.smokeWindowWidthIs(narrower), sidebar.smokeEdgeTargetsAreValid,
                      sidebar.smokeWindowIdentity(windows[0].id) == rowIdentity else {
                    sidebar.close()
                    return fail("sidebar live resize mismatch: \(sidebar.smokeLayoutDescription)")
                }
                sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                               alwaysVisible: false, fullscreen: true, sidebarWidth: width, position: position)
                let frames = sidebar.smokeSidebarFrames
                sidebar.smokeUpdateHover(pointer: CGPoint(x: frames.edge.midX, y: frames.edge.midY), now: 2)
                guard edgeFrame(sidebar.frame, in: screen.frame, position: position, width: width) else {
                    sidebar.close()
                    return fail("custom sidebar width was lost on fullscreen hover")
                }
                sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                               alwaysVisible: true, fullscreen: false, sidebarWidth: width, position: position,
                               itemDisplayMode: .icon)
                guard abs(sidebar.frame.width - 44) < 1 else {
                    sidebar.close()
                    return fail("sidebar width affected icons-only layout")
                }
            }
        }
        sidebar.smokeBeginDrag()
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false,
                       sidebarWidth: CGFloat(AppSettings.sidebarWidthRange.upperBound))
        sidebar.smokeEndDrag()
        guard abs(sidebar.frame.width - CGFloat(AppSettings.sidebarWidthRange.upperBound)) < 1 else {
            sidebar.close()
            return fail("sidebar width update during drag was lost")
        }

        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false, position: .bottom,
                       itemDisplayMode: .icon)
        sidebar.contentView?.layoutSubtreeIfNeeded()
        guard sidebar.smokePositionLayoutIsValid, sidebar.smokeTitleVisibilityIsValid,
              sidebar.smokeWindowMenusAreValid(windowIDs: [windows[0].id]),
              sidebar.smokeWindowItemsAreValid(showsTitle: false, maximumWidth: 44),
              sidebar.smokeBottomItemsFit(windowCount: 1, maximumWindowWidth: 44),
              sidebar.smokeWindowWidthIs(44),
              sidebar.frame.width < area.width,
              abs(sidebar.frame.midX - area.midX) < 1,
              sidebar.frame.minX >= area.minX, sidebar.frame.maxX <= area.maxX,
              sidebar.frame.minY >= area.minY, sidebar.frame.maxY <= area.maxY else {
            sidebar.close()
            return fail("sidebar bottom icon layout mismatch: \(sidebar.smokeLayoutDescription)")
        }
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                       alwaysVisible: true, fullscreen: false, position: .bottom,
                       itemDisplayMode: .iconAndTitle, showsAppNames: true)
        sidebar.contentView?.layoutSubtreeIfNeeded()
        guard sidebar.smokeBottomItemsFit(windowCount: 1, maximumWindowWidth: 240),
              sidebar.smokeShowsAppNames, sidebar.smokeEdgeTargetsAreValid,
              sidebar.smokeWindowMenusAreValid(windowIDs: [windows[0].id]),
              sidebar.smokeWindowWidthIs(240), sidebar.frame.width < area.width,
              abs(sidebar.frame.midX - area.midX) < 1 else {
            sidebar.close()
            return fail("sidebar bottom compact title layout mismatch: \(sidebar.smokeLayoutDescription)")
        }
        let originalBottomFrame = sidebar.frame
        for width in [CGFloat(AppSettings.sidebarWidthRange.lowerBound),
                      CGFloat(AppSettings.sidebarWidthRange.upperBound)] {
            sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                           alwaysVisible: true, fullscreen: false, sidebarWidth: width, position: .bottom)
            guard sidebar.frame.approximatelyEquals(originalBottomFrame), sidebar.smokeWindowWidthIs(240) else {
                sidebar.close()
                return fail("sidebar width affected bottom layout")
            }
        }
        let bottomGroups = [WindowGroup(id: GroupStore.ungroupedID, name: "未分组")] + (1...11).map {
            WindowGroup(id: "bottom-group-\($0)", name: "Bottom Group \($0)")
        }
        var bottomWindows: [String: [WindowInfo]] = [:]
        for (index, window) in windows.enumerated() {
            bottomWindows[bottomGroups[index % 3].id, default: []].append(window)
        }
        for mode in SidebarItemDisplayMode.allCases {
            sidebar.update(groups: bottomGroups, windowsByGroup: bottomWindows,
                           alwaysVisible: true, fullscreen: false, position: .bottom,
                           itemDisplayMode: mode)
            sidebar.contentView?.layoutSubtreeIfNeeded()
            let overflows = area.width < CGFloat(36 * windows.count + 44 * bottomGroups.count)
            guard sidebar.smokePositionLayoutIsValid, sidebar.smokeTitleVisibilityIsValid,
                  sidebar.smokeWindowItemsAreValid(showsTitle: false, maximumWidth: 44),
                  sidebar.smokeBottomItemsFit(windowCount: windows.count, maximumWindowWidth: 44),
                  sidebar.smokeHasOverflow == overflows,
                  sidebar.smokeKeyboardFocusIsValid(), sidebar.smokeScrollLastWindowIntoView(),
                  !overflows || abs(sidebar.frame.width - area.width) < 1,
                  abs(sidebar.frame.midX - area.midX) < 1,
                  sidebar.frame.minX >= area.minX, sidebar.frame.maxX <= area.maxX,
                  sidebar.frame.minY >= area.minY, sidebar.frame.maxY <= area.maxY else {
                sidebar.close()
                return fail("sidebar bottom \(mode.rawValue) layout mismatch: \(sidebar.smokeLayoutDescription)")
            }
        }

        let firstGroupID = "smoke-group-1"
        let secondGroupID = "smoke-group-2"
        let dragGroups = [
            WindowGroup(id: GroupStore.ungroupedID, name: "未分组"),
            WindowGroup(id: firstGroupID, name: "Group 1"),
            WindowGroup(id: secondGroupID, name: "Group 2")
        ]
        let originalWindows = [
            GroupStore.ungroupedID: [windows[0]],
            firstGroupID: [windows[1], windows[2]],
            secondGroupID: [windows[3]]
        ]
        sidebar.update(groups: dragGroups, windowsByGroup: originalWindows,
                       alwaysVisible: true, fullscreen: false, position: .right)
        sidebar.contentView?.layoutSubtreeIfNeeded()
        let originalOrder = sidebar.smokeRowOrder
        let sourceIdentity = sidebar.smokeWindowIdentity(windows[1].id)
        sidebar.smokeBeginDrag()
        sidebar.smokePreviewWindow(windows[1].id, groupID: secondGroupID,
                                   beforeWindowID: windows[3].id)
        let previewOrder = sidebar.smokeRowOrder
        let selfHitWasStable = sidebar.smokeWindowSelfHitKeepsPreview(
            windows[1].id, groupID: secondGroupID
        )
        sidebar.smokePreviewWindow(windows[1].id, groupID: secondGroupID,
                                   beforeWindowID: windows[3].id)
        guard previewOrder != originalOrder, sidebar.smokeRowOrder == previewOrder,
              selfHitWasStable,
              sidebar.smokeWindowIdentity(windows[1].id) == sourceIdentity,
              windowMoves.isEmpty, groupMoves.isEmpty else {
            sidebar.close()
            return fail("sidebar live preview changed identity or invoked callbacks")
        }
        sidebar.smokeDestinationExited()
        guard sidebar.smokeRowOrder == originalOrder, sidebar.smokeIsDragging,
              sidebar.smokeWindowIdentity(windows[1].id) == sourceIdentity else {
            sidebar.close()
            return fail("sidebar destination exit ended source drag or replaced its view")
        }
        sidebar.smokePreviewWindow(windows[1].id, groupID: secondGroupID,
                                   beforeWindowID: windows[3].id)
        sidebar.smokeCommitPreview()
        guard windowMoves.count == 1,
              windowMoves[0].0 == windows[1].id,
              windowMoves[0].1 == secondGroupID,
              windowMoves[0].2 == windows[3].id else {
            sidebar.close()
            return fail("sidebar window drop callback mismatch: \(windowMoves)")
        }
        let refreshedWindows = [
            GroupStore.ungroupedID: [windows[0]],
            firstGroupID: [windows[2]],
            secondGroupID: [windows[1], windows[3]]
        ]
        sidebar.update(groups: dragGroups, windowsByGroup: refreshedWindows,
                       alwaysVisible: true, fullscreen: false, position: .right)
        sidebar.smokeEndDrag()
        guard sidebar.smokeRowOrder == [
            "g:\(GroupStore.ungroupedID)", "w:\(windows[0].id)",
            "g:\(firstGroupID)", "w:\(windows[2].id)",
            "g:\(secondGroupID)", "w:\(windows[1].id)", "w:\(windows[3].id)"
        ] else {
            sidebar.close()
            return fail("sidebar pending refresh was not applied after drop")
        }
        sidebar.smokeBeginDrag()
        sidebar.smokePreviewGroup(secondGroupID, beforeGroupID: firstGroupID)
        let groupPreviewOrder = sidebar.smokeRowOrder
        sidebar.smokeCommitPreview()
        sidebar.smokeEndDrag()
        let secondIndex = groupPreviewOrder.firstIndex(of: "g:\(secondGroupID)") ?? .max
        let firstIndex = groupPreviewOrder.firstIndex(of: "g:\(firstGroupID)") ?? -1
        guard groupPreviewOrder.first == "g:\(GroupStore.ungroupedID)",
              secondIndex < firstIndex,
              groupMoves.count == 1, groupMoves[0].0 == secondGroupID,
              groupMoves[0].1 == firstGroupID else {
            sidebar.close()
            return fail("sidebar group preview or callback mismatch")
        }
        sidebar.smokeBeginDrag()
        sidebar.smokeDestinationEntered()
        sidebar.smokeEndDrag()
        guard !sidebar.smokeIsDragging else {
            sidebar.close()
            return fail("sidebar remained in dragging state after source cancellation")
        }

        let coordinateWindows = [
            GroupStore.ungroupedID: [windows[4], windows[5]],
            firstGroupID: [windows[6], windows[7]],
            secondGroupID: [windows[8], windows[9]]
        ]
        for position in SidebarPosition.allCases {
            sidebar.update(groups: dragGroups, windowsByGroup: coordinateWindows,
                           alwaysVisible: true, fullscreen: false, position: position)
            let coordinates = sidebar.smokeRowCoordinates
            sidebar.smokeBeginDrag()
            sidebar.smokePreviewWindow(windows[4].id, at: coordinates[9])
            guard sidebar.smokeRowOrder == [
                "g:\(GroupStore.ungroupedID)", "w:\(windows[5].id)",
                "g:\(firstGroupID)", "w:\(windows[4].id)", "w:\(windows[6].id)", "w:\(windows[7].id)",
                "g:\(secondGroupID)", "w:\(windows[8].id)", "w:\(windows[9].id)"
            ] else {
                sidebar.close()
                return fail("sidebar group header did not insert at the start: \(sidebar.smokeRowOrder)")
            }
            sidebar.smokeEndDrag()
            for source in windows[4...9] {
                sidebar.smokeBeginDrag()
                for coordinate in coordinates + coordinates.reversed() {
                    sidebar.smokePreviewWindow(source.id, at: coordinate)
                    let order = sidebar.smokeRowOrder
                    for _ in 0..<4 {
                        sidebar.smokePreviewWindow(source.id, at: coordinate)
                        guard sidebar.smokeRowOrder == order else {
                            sidebar.close()
                            return fail("sidebar stationary drop moved at \(position) \(coordinate): \(order) -> \(sidebar.smokeRowOrder)")
                        }
                    }
                }
                sidebar.smokeEndDrag()
            }
        }

        let pinStore = GroupStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("groups.json"))
        let pinWindows = Array(windows.prefix(4))
        pinStore.reconcile(pinWindows)
        pinStore.togglePin(id: windows[0].id)
        pinStore.togglePin(id: windows[1].id)
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: pinWindows],
                       alwaysVisible: true, fullscreen: false, position: .right)
        sidebar.smokeBeginDrag()
        sidebar.smokePreviewWindow(windows[3].id, at: sidebar.smokeRowCoordinates[5])
        let pinnedPreviewIDs = sidebar.smokeRowOrder.compactMap { $0.hasPrefix("w:") ? String($0.dropFirst(2)) : nil }
        pinStore.moveWindow(id: windows[3].id, to: GroupStore.ungroupedID, before: windows[1].id,
                            visibleOrderByGroup: [GroupStore.ungroupedID: pinnedPreviewIDs])
        guard pinnedPreviewIDs == pinStore.windows(in: GroupStore.ungroupedID).map(\.id),
              pinnedPreviewIDs == [windows[0].id, windows[3].id, windows[1].id, windows[2].id],
              pinStore.pinPosition(id: windows[0].id) == 0,
              pinStore.pinPosition(id: windows[1].id) == 2 else {
            sidebar.close()
            return fail("sidebar pinned preview differs from committed order: \(pinnedPreviewIDs)")
        }
        sidebar.smokeEndDrag()

        // Check that Tab steps only move the focus ring. Rebuilding every row here
        // makes switching expensive and also restarts live previews.
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: windows],
                       alwaysVisible: true, fullscreen: false, showCreateGroup: false, showsHeaders: false)
        sidebar.setKeyboardPresentation(centered: true, scale: 1.25, query: "", matches: windows.count)
        sidebar.setSwitching(true)
        let identities = windows.map { sidebar.smokeWindowIdentity($0.id) }
        for index in 0..<20 { sidebar.setKeyboardSelection(.window(windows[index].id)) }
        guard identities.allSatisfy({ $0 != nil }),
              identities == windows.map({ sidebar.smokeWindowIdentity($0.id) }) else {
            return fail("Tab rebuilt unified sidebar rows")
        }
        NSLog("Finished sidebar actions")
        print("Sidebar: 200 windows, 20 selection steps, all row identities preserved")
        sidebar.setSwitching(false)
        // Same windows and position: toggle names, cross the layout breakpoint,
        // then change the option during a drag.
        let sampleRows = [GroupStore.ungroupedID: [windows[0]]]
        for (width, names, height) in [(188, false, 25), (188, true, 25), (94, true, 40), (188, true, 25)] {
            sidebar.update(groups: groups, windowsByGroup: sampleRows, alwaysVisible: true, fullscreen: false,
                           showCreateGroup: false, sidebarWidth: CGFloat(width), showsAppNames: names, showsHeaders: false)
            guard sidebar.smokeNaturalContentHeight == CGFloat(height), sidebar.smokeEdgeTargetsAreValid,
                  sidebar.smokeShowsAppNames == names else { return fail("app name layout at width \(width), names=\(names)") }
        }
        sidebar.smokeBeginDrag()
        sidebar.update(groups: groups, windowsByGroup: sampleRows, alwaysVisible: true, fullscreen: false,
                       showCreateGroup: false, showsAppNames: false, showsHeaders: false)
        sidebar.smokeEndDrag()
        guard !sidebar.smokeShowsAppNames else { return fail("app name change during drag lost") }

        let shortTitle = WindowInfo(id: "short", appID: "test", appName: "Microsoft Outlook", title: "Inbox",
                                    processID: ProcessInfo.processInfo.processIdentifier)
        sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [shortTitle]], alwaysVisible: true,
                       fullscreen: false, sidebarWidth: 208, showsAppNames: true)
        guard sidebar.smokeAppNamesFit else { return fail("app name truncated next to a short title") }

        for mode in [WindowPreviewMode.snapshot, .live] {
            for position in SidebarPosition.allCases {
                for display in SidebarItemDisplayMode.allCases {
                    let width = position == .left ? AppSettings.sidebarWidthRange.lowerBound : AppSettings.defaultSidebarWidth
                    sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: [windows[0]]],
                                   alwaysVisible: true, fullscreen: false, sidebarWidth: CGFloat(width),
                                   position: position, itemDisplayMode: display, previewMode: mode,
                                   showsAppNames: true, pins: [windows[0].id])
                    let height: CGFloat = position == .bottom ? 44 : (display == .icon ? 68 : 82)
                    guard sidebar.smokeEdgeTargetsAreValid, sidebar.smokeNaturalContentHeight == height,
                          sidebar.smokeShowsAppNames == (display == .iconAndTitle),
                          sidebar.smokePreviewLayoutIsValid() else {
                        return fail("preview hit regions or no-permission fallback failed: \(mode) \(position) \(display)")
                    }
                }
            }
        }
        for position in SidebarPosition.allCases {
            for mode in WindowPreviewMode.allCases {
                for percent in [CGFloat(20), 65] {
                    sidebar.update(groups: groups, windowsByGroup: [GroupStore.ungroupedID: Array(windows.prefix(4))],
                                   alwaysVisible: true, fullscreen: false, showCreateGroup: false,
                                   switcherWidthPercent: percent, position: position, previewMode: mode, showsAppNames: true)
                    sidebar.setKeyboardPresentation(centered: true, scale: 1.5, query: "Window", matches: 4)
                    sidebar.setSwitching(true)
                    sidebar.setKeyboardSelection(.window(windows[3].id))
                    guard sidebar.smokeSwitcherWidthIs(percent), sidebar.smokeSwitcherSelectionFits(mode) else {
                        return fail("switcher width or selection failed: \(position) \(mode) \(percent) \(sidebar.smokeLayoutDescription)")
                    }
                }
                sidebar.setSwitching(false)
            }
        }
        defer { sidebar.close() }
        if let path = ProcessInfo.processInfo.environment["SWITCHRAIL_SIDEBAR_PROOFS"], !path.isEmpty {
            guard path.hasPrefix("/") else { return fail("SWITCHRAIL_SIDEBAR_PROOFS must be an absolute path") }
            do { try renderProofs(sidebar, in: URL(fileURLWithPath: path, isDirectory: true)) }
            catch { return fail("sidebar proof export failed: \(error)") }
        }
        return true
    }

    // Only the fixture's own views are rendered. A nonexistent PID makes the
    // normal icon resolver use the bundle identifier without launching any apps.
    private static func renderProofs(_ panel: SidebarPanel, in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let view = panel.contentView else { throw CocoaError(.fileWriteUnknown) }
        view.wantsLayer = true
        func writeProof(_ name: String) throws {
            try exportView(view, to: directory, name: name)
            // The offscreen glass compositor can return a solid white panel.
            // Keep that capture and render the fixture's own rows separately.
            if let content = panel.smokeGlassContent {
                content.wantsLayer = true
                try exportView(content, to: directory, name: name + "-content")
            }
        }
        func window(_ bundle: String, _ name: String, _ title: String) -> WindowInfo {
            WindowInfo(id: bundle, appID: "com.apple.\(bundle)", appName: name, title: title, processID: .max)
        }
        let groups = [WindowGroup(id: GroupStore.ungroupedID, name: "Ungrouped"),
                      WindowGroup(id: "research", name: "Research"),
                      WindowGroup(id: "project", name: "Switchrail")]
        let rows = [groups[0].id: [window("finder", "Finder", "Downloads"), window("mail", "Mail", "Inbox")],
                    groups[1].id: [window("Safari", "Safari", "Grid flexibility"), window("Notes", "Notes", "Field notes"),
                                   window("Preview", "Preview", "Load forecast.pdf")],
                    groups[2].id: [window("Terminal", "Terminal", "Switchrail — zsh"), window("TextEdit", "TextEdit", "Release notes")]]
        let titles = [groups[0].id: [
            window("finder", "Finder", "Research interviews and transcripts"),
            window("Safari", "Safari", "Field guide to the birds of North America"),
            window("Notes", "Notes", "Field notes — December shoreline survey"),
            window("Preview", "Preview", "Shoreline survey — annotated maps.pdf")
        ]]
        let colors = [NSColor.systemBlue, .systemTeal, .systemOrange, .systemGreen]
        panel.appearance = NSAppearance(named: .aqua)
        for percent in [CGFloat(20), 35, 60] {
            for mode in WindowPreviewMode.allCases {
                panel.update(groups: [groups[0]], windowsByGroup: titles, alwaysVisible: true, fullscreen: false,
                             showCreateGroup: false, switcherWidthPercent: percent, position: .right,
                             language: .en, previewMode: mode, showsAppNames: true, showsHeaders: false)
                panel.setKeyboardPresentation(centered: true, scale: 1.25, query: "", matches: 4, showCommandsHint: true)
                panel.setSwitching(true)
                panel.setKeyboardSelection(.window("Notes"))
                if mode != .off { panel.smokeSetPreviews(colors.map(samplePreview)) }
                try writeProof("width-\(Int(percent))-\(mode.rawValue)")
                panel.setSwitching(false)
            }
        }
        panel.updateBadges(["com.apple.mail": "3"])
        panel.updateFocusedWindow("Safari")
        for (style, name) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            panel.appearance = NSAppearance(named: name)
            for layout in ["sidebar", "switcher", "bottom", "names", "previews"] {
                let previews = layout == "previews"
                let switching = layout == "switcher" || previews
                panel.update(groups: groups, windowsByGroup: rows, alwaysVisible: true, fullscreen: false,
                             showCreateGroup: !switching, verticalAlignment: .bottom,
                             sidebarWidth: switching ? 256 : (layout == "names" ? 228 : 208),
                             position: layout == "bottom" ? .bottom : .right,
                             language: AppLanguage(rawValue: "en") ?? .system,
                             previewMode: previews ? .snapshot : .off,
                             showsAppNames: previews || layout == "names" || layout == "bottom", pins: ["Terminal"])
                if switching {
                    panel.setKeyboardPresentation(centered: true, scale: 1.25, query: "", matches: 7, showCommandsHint: true)
                    panel.setSwitching(true)
                    panel.setKeyboardSelection(.window("Notes"))
                }
                if previews {
                    // Synthetic captures only. No Screen Recording access needed on CI.
                    panel.smokeSetPreviews([NSColor.systemBlue, .systemTeal, .systemGreen, .systemOrange,
                                            .systemIndigo, .darkGray, .systemRed].map(samplePreview))
                }
                try writeProof("\(layout)-\(style)")
                panel.setSwitching(false)
            }
        }
    }

    private static func samplePreview(_ accent: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 260, height: 160), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            accent.withAlphaComponent(0.2).setFill()
            NSRect(x: 0, y: 0, width: 64, height: 160).fill()
            accent.setFill()
            NSRect(x: 6, y: 114, width: 52, height: 14).fill()
            NSRect(x: 76, y: 99, width: 172, height: 32).fill()
            NSColor.lightGray.setFill()
            for y in stride(from: 80, through: 20, by: -15) {
                NSRect(x: 76, y: CGFloat(y), width: y == 20 ? 90 : 164, height: 6).fill()
            }
            return true
        }
    }

    static func exportView(_ view: NSView, to directory: URL, name: String) throws {
        func write(_ bitmap: NSBitmapImageRep, _ suffix: String) throws {
            guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: directory.appendingPathComponent("\(name)\(suffix).png"), options: .atomic)
        }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush()
        let rect = view.bounds
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: rect) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: rect, to: bitmap)
        try write(bitmap, "")

        // AppKit's view cache can omit layer-only highlights. Also render that
        // tree on a system background, without sampling the desktop behind glass.
        guard let layer = view.layer,
              let context = CGContext(data: nil, width: Int(ceil(rect.width * 2)), height: Int(ceil(rect.height * 2)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        context.scaleBy(x: 2, y: 2)
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            context.setFillColor(NSColor.windowBackgroundColor.cgColor)
            context.fill(rect)
            layer.render(in: context)
        }
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        try write(NSBitmapImageRep(cgImage: image), "-layers")
    }

    private static func edgeFrame(_ frame: NSRect, in area: NSRect,
                                  position: SidebarPosition, width: CGFloat) -> Bool {
        let centered = abs(frame.midY - area.midY) < 1
        switch position {
        case .left: return centered && abs(frame.minX - area.minX) < 1 && abs(frame.width - width) < 1
        case .right: return centered && abs(frame.maxX - area.maxX) < 1 && abs(frame.width - width) < 1
        case .bottom:
            return abs(frame.midX - area.midX) < 1 && abs(frame.minY - area.minY) < 1
                && abs(frame.height - width) < 1
        }
    }

    private static func naturalHeightIsValid(_ sidebar: SidebarPanel, in area: NSRect) -> Bool {
        abs(sidebar.frame.height - min(sidebar.smokeNaturalContentHeight, area.height)) < 1
            && abs(sidebar.frame.midY - area.midY) < 1
    }

    private static func checkWindowShrink(on screen: NSScreen) -> Bool {
        let bounds = screen.visibleFrame
        let start = CGRect(x: floor(bounds.midX - 300), y: floor(bounds.midY - 200), width: 600, height: 400)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let other = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
        for w in [other, window] {
            w.isReleasedWhenClosed = false
            w.setFrame(start, display: true)
            w.orderFront(nil)
        }
        defer { window.close(); other.close() }
        let untouched = other.frame
        guard !WindowCommand.shrink(other) else { return false }
        window.minSize = CGSize(width: 470, height: 260)
        for size in [CGSize(width: 540, height: 360), CGSize(width: 486, height: 324),
                     CGSize(width: 470, height: 292), CGSize(width: 470, height: 263),
                     CGSize(width: 470, height: 260), CGSize(width: 470, height: 260)] {
            guard WindowCommand.shrink(window), other.frame == untouched,
                  window.frame.size == size, abs(window.frame.midX - start.midX) <= 1,
                  abs(window.frame.midY - start.midY) <= 1, bounds.contains(window.frame) else {
                NSLog("Expected %@ around %@, got %@", NSStringFromSize(size), NSStringFromRect(start),
                      NSStringFromRect(window.frame))
                return false
            }
        }
        return true
    }

    private static func fail(_ message: String) -> Bool {
        FileHandle.standardError.write(Data("PanelSmokeCheck failed: \(message)\n".utf8))
        return false
    }
}
