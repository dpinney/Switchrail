import Foundation

public struct WindowInfo: Identifiable, Equatable {
    public let id: String
    public let appID: String
    public let appName: String
    public var title: String
    public var documentURL: String?
    public let processID: Int32
    /// Ephemeral compositor identifier. Group persistence uses document/title identity.
    public let windowID: UInt32?
    public var space: WindowSpace?
    public var isOnCurrentSpace: Bool { space?.isCurrent ?? true }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    /// Keep the app legible when truncating a long title, including titles that
    /// already end in a browser or editor name. Search and persistence use the original.
    public var listTitles: (window: String, app: String?) {
        let title = displayTitle
        let app = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !app.isEmpty, title.caseInsensitiveCompare(app) != .orderedSame else {
            return (title, nil)
        }
        for separator in [" — ", " – ", " - ", " · ", " | "] {
            if let suffix = title.range(of: separator + app, options: [.backwards, .anchored, .caseInsensitive]) {
                return (String(title[..<suffix.lowerBound]), app)
            }
        }
        return (title, app)
    }

    public init(id: String, appID: String, appName: String, title: String,
                documentURL: String? = nil, processID: Int32, space: WindowSpace? = nil,
                windowID: UInt32? = nil) {
        self.id = id
        self.appID = appID
        self.appName = appName
        self.title = title
        self.documentURL = documentURL
        self.processID = processID
        self.windowID = windowID
        self.space = space
    }
}
