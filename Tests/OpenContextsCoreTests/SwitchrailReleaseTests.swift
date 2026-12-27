import XCTest
@testable import OpenContextsCore

final class SwitchrailReleaseTests: XCTestCase {
    private let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" // abc
    private let commit = String(repeating: "a", count: 40)
    private let manifestURL = "https://api.github.com/repos/dpinney/Switchrail/contents/updates/stable.json?ref=main"
    private let runURL = "https://api.github.com/repos/dpinney/Switchrail/actions/runs/12345678901"

    private var manifest: String {
        """
        {"version":"0.11.0","size":3,"sha256":"\(digest)","commit":"\(commit)","runID":12345678901}
        """
    }
    private var run: String {
        """
        {"id":12345678901,"run_attempt":2,"repository":{"id":1512923825,"full_name":"dpinney/Switchrail"},
         "path":".github/workflows/mac-checks.yml","head_branch":"main","event":"push",
         "head_sha":"\(commit)","status":"completed","conclusion":"success"}
        """
    }
    private var jobs: String {
        """
        {"jobs":[{"name":"Release \(digest)","run_id":12345678901,"head_sha":"\(commit)",
                  "status":"completed","conclusion":"success"}]}
        """
    }

    private func check(_ current: String = "0.9.9", build: String? = nil,
                       attempt: String? = nil) async throws -> SwitchrailRelease? {
        try await SwitchrailRelease.check(currentVersion: current) { url, limit in
            switch url.absoluteString {
            case self.manifestURL:
                XCTAssertEqual(limit, 4096)
                return Data(self.manifest.utf8)
            case self.runURL: return Data((build ?? self.run).utf8)
            case self.runURL + "/attempts/2/jobs": return Data((attempt ?? self.jobs).utf8)
            default:
                XCTFail("Untrusted URL \(url)")
                throw URLError(.badURL)
            }
        }
    }

    func testStrictManifestFields() throws {
        let parsed = try SwitchrailRelease.validate(Data(manifest.utf8))
        XCTAssertEqual(parsed.runID, 12345678901)
        XCTAssertEqual(parsed.commit, commit)
        XCTAssertEqual(parsed.size, 3)
        XCTAssertEqual(parsed.sha256, digest)
        XCTAssertEqual(parsed.version, "0.11.0")
        func rejects(_ field: String, _ replacements: [String]) {
            for value in replacements {
                let bad = manifest.replacingOccurrences(of: field, with: value)
                XCTAssertThrowsError(try SwitchrailRelease.validate(Data(bad.utf8)), bad)
            }
        }
        rejects("0.11.0", ["", "0", "1.2", "1.2.3.4", "01.2.3", ".2.3", "1.2.3-beta", "-1.2.3",
                           "1.+2.3", "0.11.0/../../", "1.2.3 ", "1.2.2147483648", "99999999999999999999.2.3"])
        rejects("12345678901", ["0", "-2", "null", "true", "1.5"])
        rejects("\"size\":3", ["\"size\":0", "\"size\":-3", "\"size\":33554433", "\"size\":\"3\""])
        rejects(digest, [digest.uppercased(), digest + "f", "z" + String(digest.dropFirst()), ""])
        rejects(commit, [commit.uppercased(), String(commit.dropLast()), ""])
        XCTAssertThrowsError(try SwitchrailRelease.validate(Data("{}".utf8)))
        let oversized = manifest + String(repeating: " ", count: 4096)
        XCTAssertThrowsError(try SwitchrailRelease.validate(Data(oversized.utf8)))
    }

    func testNoDowngradeOrExtraRequestsWhenCurrent() async throws {
        for version in ["0.11.0", "0.11.1", "0.12.0", "1.0.0"] {
            let result = try await SwitchrailRelease.check(currentVersion: version) { url, _ in
                XCTAssertEqual(url.absoluteString, self.manifestURL)
                return Data(self.manifest.utf8)
            }
            XCTAssertNil(result)
        }
        do {
            _ = try await SwitchrailRelease.check(currentVersion: "dev") { _, _ in
                XCTFail("Invalid installed version")
                return Data()
            }
            XCTFail("Should reject invalid version")
        } catch {}
    }

    func testRejectsWrongRunOrDigestJob() async {
        for field in ["12345678901", "1512923825", "dpinney", "mac-checks.yml", "main", "push",
                      commit, "completed", "success"] {
            let invalid = run.replacingOccurrences(of: field, with: "1")
            do {
                _ = try await check(build: invalid)
                XCTFail("Accepted wrong run field \(field)")
            } catch {}
        }
        for field in ["12345678901", "Release", digest, commit, "completed", "success"] {
            let invalid = jobs.replacingOccurrences(of: field, with: "1")
            do {
                _ = try await check(attempt: invalid)
                XCTFail("Accepted wrong job field \(field)")
            } catch {}
        }
    }

    func testOnlyVerifiedBytesAreWrittenAndWithoutOverwriting() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let candidate = try SwitchrailRelease.validate(Data(manifest.utf8))
        do {
            _ = try await candidate.download(to: dir) { _, _ in
                XCTFail("Manifest alone cannot authorize a download")
                return Data("abc".utf8)
            }
            XCTFail("Unchecked build")
        } catch {}

        let checked = try await check()
        let release = try XCTUnwrap(checked)
        let target = dir.appendingPathComponent("Switchrail.zip")
        for bad in ["ab", "abd", "abcd"] {
            do {
                _ = try await release.download(to: dir) { _, _ in Data(bad.utf8) }
                XCTFail("Invalid download accepted")
            } catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        }
        let file = try await release.download(to: dir) { url, limit in
            XCTAssertEqual(url.absoluteString,
                "https://github.com/dpinney/Switchrail/releases/download/switchrail-v0.11.0/Switchrail-0.11.0.zip")
            XCTAssertEqual(limit, 3)
            return Data("abc".utf8)
        }
        XCTAssertEqual(file, target)
        XCTAssertEqual(try Data(contentsOf: file), Data("abc".utf8))
        do {
            _ = try await release.download(to: dir) { _, _ in Data("abc".utf8) }
            XCTFail("Overwrote an existing file")
        } catch {}
    }

    func testRedirectPolicy() {
        let source = URL(string: "https://github.com/dpinney/Switchrail/releases/download")
        let host = "release-assets.githubusercontent.com"
        let valid = URL(string: "https://\(host)/asset?key=value")
        XCTAssertTrue(SwitchrailRelease.GitHub.allowsRedirect(from: source, to: valid))
        for url in [URL(string: manifestURL), URL(string: runURL), valid, nil] {
            XCTAssertFalse(SwitchrailRelease.GitHub.allowsRedirect(from: url, to: valid))
        }
        for url in ["http://\(host)", "https://\(host).example", "https://user@\(host)",
                    "https://\(host)@example.com", "https://\(host):444", "file:///tmp/asset"] {
            XCTAssertFalse(SwitchrailRelease.GitHub.allowsRedirect(from: source, to: URL(string: url)))
        }
    }
}
