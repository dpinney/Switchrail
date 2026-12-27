import CryptoKit
import Foundation

/// Only a newer release from the fork's successful main-branch build can be downloaded.
/// The manifest contains no URLs, commands, signing identities, or installation paths.
public struct SwitchrailRelease: Sendable {
    public let version: String
    public let sha256: String
    public let size: Int
    public let commit: String
    public let runID: Int

    private var verified = false
    private static let repository = "dpinney/Switchrail"
    private static let manifestURL = URL(string: "https://api.github.com/repos/\(repository)/contents/updates/stable.json?ref=main")!
    private static let manifestLimit = 4096
    typealias Fetch = (URL, Int) async throws -> Data

    public static func check(currentVersion: String) async throws -> SwitchrailRelease? {
        try await check(currentVersion: currentVersion, fetch: GitHub.fetch)
    }

    public func download(to directory: URL) async throws -> URL {
        try await download(to: directory, fetch: GitHub.fetch)
    }

    /// Parse metadata for diagnostics. This alone never authorizes a download.
    public static func validate(_ data: Data) throws -> SwitchrailRelease {
        struct Manifest: Decodable {
            let version, sha256, commit: String
            let size, runID: Int
        }

        func hex(_ s: String, _ length: Int) -> Bool {
            s.utf8.count == length && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }

        guard data.count <= manifestLimit,
              let m = try? JSONDecoder().decode(Manifest.self, from: data),
              components(m.version) != nil, hex(m.sha256, 64), hex(m.commit, 40),
              (1...32 * 1024 * 1024).contains(m.size), m.runID > 0 else { throw Failure.manifest }
        return SwitchrailRelease(version: m.version, sha256: m.sha256, size: m.size, commit: m.commit, runID: m.runID)
    }

    private static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == 3, values.allSatisfy({ (0...Int(Int32.max)).contains($0) }),
              values.map({ String($0) }).joined(separator: ".") == version else { return nil }
        return values
    }

    static func check(currentVersion: String, fetch: Fetch) async throws -> SwitchrailRelease? {
        guard let current = components(currentVersion) else { throw Failure.manifest }
        var release = try await validate(fetch(manifestURL, manifestLimit))
        guard let next = components(release.version), current.lexicographicallyPrecedes(next) else { return nil }

        // An ordinary check needs one request. For a new version, bind the exact
        // published digest to a successful job in the same workflow attempt.
        let run = URL(string: "https://api.github.com/repos/\(repository)/actions/runs/\(release.runID)")!
        let attempt = try await release.validateRun(fetch(run, 512 * 1024))
        let jobs = URL(string: "\(run.absoluteString)/attempts/\(attempt)/jobs")!
        try await release.validateJobs(fetch(jobs, 512 * 1024))
        release.verified = true
        return release
    }

    private func validateRun(_ data: Data) throws -> Int {
        struct Run: Decodable {
            struct Repository: Decodable {
                let id: Int
                let full_name: String
            }
            let id, run_attempt: Int
            let repository: Repository
            let path, head_branch, head_sha, event, status, conclusion: String
        }
        guard let run = try? JSONDecoder().decode(Run.self, from: data),
              run.repository.id == 1512923825, run.repository.full_name == Self.repository,
              run.id == runID, run.run_attempt > 0,
              run.path == ".github/workflows/mac-checks.yml", run.event == "push",
              run.head_branch == "main", run.head_sha == commit,
              run.status == "completed", run.conclusion == "success" else { throw Failure.build }
        return run.run_attempt
    }

    private func validateJobs(_ data: Data) throws {
        struct Attempt: Decodable {
            struct Job: Decodable {
                let run_id: Int
                let name, head_sha, status: String
                let conclusion: String?
            }
            let jobs: [Job]
        }
        guard let attempt = try? JSONDecoder().decode(Attempt.self, from: data),
              attempt.jobs.contains(where: {
                  $0.run_id == runID && $0.head_sha == commit && $0.name == "Release \(sha256)" &&
                  $0.status == "completed" && $0.conclusion == "success"
              }) else { throw Failure.build }
    }

    func download(to directory: URL, fetch: Fetch) async throws -> URL {
        guard verified else { throw Failure.build }
        let path = "releases/download/switchrail-v\(version)/Switchrail-\(version).zip"
        let url = URL(string: "https://github.com/\(Self.repository)/\(path)")!
        let bytes = try await fetch(url, size)
        guard bytes.count == size,
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == sha256
        else { throw Failure.archive }
        try Task.checkCancellation()
        let file = directory.appendingPathComponent("Switchrail.zip")
        try bytes.write(to: file, options: .withoutOverwriting)
        return file
    }

    public enum Failure: LocalizedError {
        case manifest, build, archive, response, rateLimit

        public var errorDescription: String? {
            switch self {
            case .rateLimit: return "GitHub’s request limit was reached. Try again later."
            case .manifest: return "Invalid Switchrail release information."
            case .build: return "Couldn’t verify the Switchrail build on GitHub."
            case .archive: return "The download didn’t match the verified build."
            case .response: return "GitHub didn’t return the expected update data."
            }
        }
    }

    /// Reject redirects for metadata. GitHub serves release assets via one HTTPS redirect.
    final class GitHub: NSObject, URLSessionTaskDelegate {
        static func allowsRedirect(from source: URL?, to target: URL?) -> Bool {
            guard let target else { return false }
            return source?.scheme == "https" && source?.host == "github.com" && target.scheme == "https" &&
                target.host == "release-assets.githubusercontent.com" &&
                target.user == nil && target.password == nil && target.port == nil
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(Self.allowsRedirect(from: response.url, to: request.url) ? request : nil)
        }

        static func fetch(_ url: URL, limit: Int) async throws -> Data {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.urlCredentialStorage = nil
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 120
            let session = URLSession(configuration: config, delegate: GitHub(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(url: url)
            request.setValue("Switchrail-Updater", forHTTPHeaderField: "User-Agent")
            if url.host == "api.github.com" {
                let accept = url == SwitchrailRelease.manifestURL
                    ? "application/vnd.github.raw+json" : "application/vnd.github+json"
                request.setValue(accept, forHTTPHeaderField: "Accept")
            }
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse,
                  http.url == url || allowsRedirect(from: url, to: http.url) else { throw Failure.response }
            if http.statusCode == 429 ||
                (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
                throw Failure.rateLimit
            }
            guard http.statusCode == 200, http.expectedContentLength <= Int64(limit) else { throw Failure.response }
            var data = Data()
            data.reserveCapacity(limit)
            for try await byte in bytes {
                guard data.count < limit else { throw Failure.response }
                data.append(byte)
            }
            try Task.checkCancellation()
            return data
        }
    }
}
