import OpenContextsCore
import SwiftUI

struct ReportBugButton: View {
    @Environment(\.openURL) private var openURL
    let language: AppLanguage
    @State private var checking = false
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    notice = nil
                    checking = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "ladybug").accessibilityHidden(true)
                        Text(L10n.text("Report a bug on GitHub", language: language))
                        Image(systemName: "arrow.up.right").font(.caption.bold()).accessibilityHidden(true)
                    }
                }
                .disabled(checking)
                if checking { ProgressView().controlSize(.small) }
            }
            if let notice {
                Text(L10n.text(notice, language: language)).foregroundStyle(.secondary)
                Link("dpinney/Switchrail", destination: SwitchrailIssues.project)
            }
        }
        .buttonStyle(.link)
        .task(id: checking) {
            guard checking else { return }
            defer { checking = false }
            do {
                let enabled = try await SwitchrailIssues.isEnabled()
                try Task.checkCancellation()
                if enabled {
                    openURL(SwitchrailIssues.newIssue)
                } else {
                    notice = "GitHub Issues is disabled for this project."
                }
            } catch {
                if !Task.isCancelled { notice = "Couldn’t check GitHub Issues. Try again later." }
            }
        }
    }
}
