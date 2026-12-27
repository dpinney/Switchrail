import Foundation
@testable import OpenContextsCore
import XCTest

final class SwitchrailFeedIntegrationTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testPublicUpdateMatchesPublishedBuild() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SWITCHRAIL_LIVE_UPDATE"] == "1",
                          "The live feed check runs only when publishing a stable update.")
        let manifest = root.appendingPathComponent("updates/stable.json")
        let expected = try SwitchrailRelease.validate(Data(contentsOf: manifest))
        let release = try await liveRelease(matching: expected)
        print("Verified Switchrail \(release.version) against build \(release.runID)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = try await release.download(to: folder)
        print("Verified the public ZIP (\(release.size) bytes) against the release digest")
        let unpacked = folder.appendingPathComponent("unpacked")
        let app = unpacked.appendingPathComponent("Switchrail.app")

        // Inspect the shipped bytes. Never run the downloaded app or its helper.
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures", app.path])
        let plist = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let info = try XCTUnwrap(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "com.dpinney.Switchrail")
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, expected.version)
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "Switchrail")

        let helper = app.appendingPathComponent("Contents/Resources/update-locally.sh")
        let source = try run("/usr/bin/git", ["show", "\(expected.commit):scripts/sign-locally.sh"])
        XCTAssertFalse(source.isEmpty)
        XCTAssertEqual(try Data(contentsOf: helper), source)
    }

    // Run directly against GitHub by default. Shared CI Mac addresses can hit
    // API limits, so CI fetches only the three JSON records on its Linux runner.
    private func discover(_ expected: SwitchrailRelease) async throws -> SwitchrailRelease? {
        do {
            let candidate = try await SwitchrailRelease.check(currentVersion: "0.0.0")
            print("Mac verified the live manifest, build and digest with the production client.")
            return candidate
        } catch SwitchrailRelease.Failure.rateLimit {
            guard ProcessInfo.processInfo.environment["SWITCHRAIL_BUILD_RECORDS"] != nil else {
                throw SwitchrailRelease.Failure.rateLimit
            }
            print("Mac runner API quota exhausted. Checking this run’s anonymous Linux responses on the Mac.")
        }
        guard let path = ProcessInfo.processInfo.environment["SWITCHRAIL_BUILD_RECORDS"] else {
            throw VerificationError.feedMismatch
        }
        let folder = URL(fileURLWithPath: path)
        let runURL = "https://api.github.com/repos/dpinney/Switchrail/actions/runs/\(expected.runID)"
        let run = try Data(contentsOf: folder.appendingPathComponent("run.json"))
        let record = try XCTUnwrap(try JSONSerialization.jsonObject(with: run) as? [String: Any])
        let attempt = try XCTUnwrap(record["run_attempt"] as? Int)
        let jobs = try Data(contentsOf: folder.appendingPathComponent("jobs.json"))
        return try await SwitchrailRelease.check(currentVersion: "0.0.0") { url, limit in
            let data: Data
            switch url.absoluteString {
            case "https://api.github.com/repos/dpinney/Switchrail/contents/updates/stable.json?ref=main":
                data = try Data(contentsOf: folder.appendingPathComponent("stable.json"))
            case runURL: data = run
            case runURL + "/attempts/\(attempt)/jobs": data = jobs
            default: throw VerificationError.feedMismatch
            }
            guard data.count <= limit else { throw VerificationError.feedMismatch }
            return data
        }
    }

    private func liveRelease(matching expected: SwitchrailRelease) async throws -> SwitchrailRelease {
        // Allow for a short delay while the main branch advances.
        for delay in [0, 10, 30] {
            try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            do {
                if let live = try await discover(expected),
                   live.version == expected.version, live.sha256 == expected.sha256,
                   live.commit == expected.commit, live.size == expected.size, live.runID == expected.runID {
                    return live
                }
                print("Waiting for GitHub to serve the published manifest.")
            } catch {
                try Task.checkCancellation()
                print("Live update check failed: \(error.localizedDescription)")
            }
        }
        throw VerificationError.feedMismatch
    }

    private enum VerificationError: Error {
        case feedMismatch
        case commandFailed(String, Int32)
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = root
        process.standardOutput = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw VerificationError.commandFailed(tool, process.terminationStatus)
        }
        return bytes
    }
}
