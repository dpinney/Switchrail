import AppKit
import SwiftUI

/// Placement is shared when Switch Rail is shown at the edge. Its width is always independent.
struct SwitchBarLayout: View {
    @ObservedObject var settings: AppSettings
    private var language: AppLanguage { settings.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            choices("Position") {
                ForEach(SidebarPosition.allCases) { edge in
                    LayoutChoice(edge.title(language), diagram: .position(edge), selected: settings.sidebarPosition == edge) {
                        settings.setSidebarPosition(edge)
                    }
                }
            }
            if settings.sidebarPosition != .bottom {
                choices("Vertical alignment") {
                    ForEach(SidebarVerticalAlignment.allCases) { alignment in
                        LayoutChoice(alignment.title(language),
                                     diagram: .alignment(alignment, settings.sidebarPosition),
                                     selected: settings.sidebarVerticalAlignment == alignment) {
                            settings.setSidebarVerticalAlignment(alignment)
                        }
                    }
                }
            }
            choices("Display") {
                ForEach(SidebarItemDisplayMode.allCases) { mode in
                    LayoutChoice(mode.title(language), diagram: .display(mode, bottom: settings.sidebarPosition == .bottom),
                                 selected: settings.sidebarItemDisplayMode == mode) {
                        settings.setSidebarItemDisplayMode(mode)
                    }
                }
            }
            if settings.sidebarPosition != .bottom {
                Divider()
                WidthControl(label: "Switch Bar width", language: language,
                             value: Binding(get: { settings.sidebarWidth }, set: settings.setSidebarWidth),
                             range: AppSettings.sidebarWidthRange, reset: AppSettings.defaultSidebarWidth, unit: " pt")
                    .disabled(settings.sidebarItemDisplayMode == .icon)
            }
        }
    }

    private func choices<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsRow(L10n.text(title, language: language), alignment: .center) {
            HStack(spacing: 12) { content() }
        }
        .accessibilityElement(children: .contain)
    }
}

struct LayoutChoice: View {
    enum Diagram {
        case position(SidebarPosition)
        case alignment(SidebarVerticalAlignment, SidebarPosition)
        case display(SidebarItemDisplayMode, bottom: Bool)
        case groups(Bool)
    }

    let title: String
    let diagram: Diagram
    let selected: Bool
    let choose: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ title: String, diagram: Diagram, selected: Bool, choose: @escaping () -> Void) {
        self.title = title
        self.diagram = diagram
        self.selected = selected
        self.choose = choose
    }

    private var ink: Color {
        selected ? (scheme == .dark ? Color(red: 1, green: 0.52, blue: 0.37) : Color(nsColor: appAccentColor)) : .secondary
    }

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                illustration
                Text(title).fontWeight(selected ? .semibold : .regular)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(ink.opacity(selected ? 0.09 : (hovered ? 0.08 : 0.015)), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(ink.opacity(selected || contrast == .increased ? 1 : (hovered ? 0.6 : 0.24)),
                                  lineWidth: selected ? 2 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ink).padding(7)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var illustration: some View {
        switch diagram {
        case let .position(edge):
            screen(edge: edge)
        case let .alignment(alignment, edge):
            screen(edge: edge, alignment: alignment)
        case let .display(mode, bottom):
            items(titles: mode == .iconAndTitle, bottom: bottom, grouped: false)
                .frame(height: 54)
        case let .groups(grouped):
            items(titles: true, bottom: false, grouped: grouped)
                .frame(height: 54)
        }
    }

    private func screen(edge: SidebarPosition, alignment: SidebarVerticalAlignment? = nil) -> some View {
        let horizontal: HorizontalAlignment = edge == .bottom ? .center : (edge == .left ? .leading : .trailing)
        let vertical: VerticalAlignment = edge == .bottom || alignment == .bottom ? .bottom : (alignment == .top ? .top : .center)
        return RoundedRectangle(cornerRadius: 6)
            .fill(.primary.opacity(0.055))
            .frame(width: 82, height: 54)
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .fill(.background)
                    .frame(width: 36, height: 25)
                    .overlay(alignment: .top) { Divider().padding(.top, 6) }
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary.opacity(0.25)))
                    .offset(x: edge == .bottom ? 0 : (edge == .left ? 7 : -7), y: edge == .bottom ? -6 : 0)
            }
            .overlay(alignment: Alignment(horizontal: horizontal, vertical: vertical)) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(ink)
                    .frame(width: edge == .bottom ? 72 : 16, height: edge == .bottom ? 10 : (alignment == nil ? 44 : 22))
                    .padding(5)
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4)))
    }

    // The same miniature rows illustrate both title visibility and group boundaries.
    private func items(titles: Bool, bottom: Bool, grouped: Bool) -> some View {
        let layout = bottom ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return layout {
            ForEach(0..<3) { index in
                if grouped && index != 1 {
                    Capsule().fill(ink).frame(width: 25, height: 3)
                }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(ink).frame(width: 7, height: 7)
                    if titles {
                        Capsule().fill(ink.opacity(0.6)).frame(width: bottom ? 20 : (index == 1 ? 32 : 44), height: 4)
                    }
                }
                .padding(.leading, grouped ? 6 : 0)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }
}
