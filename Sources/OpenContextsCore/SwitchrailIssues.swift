import Foundation

/// Forks can have Issues disabled. Only consult GitHub after a click and never open
/// a URL supplied by the response, including the upstream project's issue tracker.
public enum SwitchrailIssues {
    private static let repository = "dpinney/Switchrail"
    public static let project = URL(string: "https://github.com/\(repository)")!
    public static let newIssue = project.appendingPathComponent("issues/new")

    public static func isEnabled() async throws -> Bool {
        try await isEnabled(fetch: SwitchrailRelease.GitHub.fetch)
    }

    static func isEnabled(fetch: SwitchrailRelease.Fetch) async throws -> Bool {
        struct Repository: Decodable {
            let full_name: String
            let has_issues: Bool
        }
        let url = URL(string: "https://api.github.com/repos/\(repository)")!
        let data = try await fetch(url, 64 * 1024)
        let info = try JSONDecoder().decode(Repository.self, from: data)
        return info.full_name == repository && info.has_issues
    }
}
