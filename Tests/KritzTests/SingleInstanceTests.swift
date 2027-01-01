import Darwin
import Foundation
import XCTest
@testable import Kritz

@MainActor
final class SingleInstanceTests: XCTestCase {
    private func wait(for description: String, until ready: () -> Bool) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while !ready() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw NSError(domain: "SingleInstanceTests", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(description)"])
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }
    }

    // Each child runs just this XCTest method, never Kritz's entry point. The private
    // directory isolates both the kernel lock and the activation notification.
    func testContendingLaunchesAndRecovery() throws {
        let env = ProcessInfo.processInfo.environment
        if let path = env["KRITZ_TEST_INSTANCE_DIR"], let tag = env["KRITZ_TEST_INSTANCE_TAG"] {
            let dir = URL(fileURLWithPath: path, isDirectory: true)
            func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
            try Data().write(to: file("\(tag).ready"))
            try wait(for: "launch barrier") { FileManager.default.fileExists(atPath: file("start").path) }
            var owned = false
            try SingleInstance.run(at: file("instance.lock"), onActivate: {
                do { try Data().write(to: file("\(tag).activated")) } catch { XCTFail("\(error)") }
            }) {
                owned = true
                try "owner".write(to: file(tag), atomically: true, encoding: .utf8)
                try wait(for: "owner shutdown") { FileManager.default.fileExists(atPath: file("\(tag).quit").path) }
            }
            if !owned { try "duplicate".write(to: file(tag), atomically: true, encoding: .utf8) }
            return
        }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("KritzTests-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
        var children: [Process] = []
        defer {
            for child in children where child.isRunning {
                kill(child.processIdentifier, SIGKILL)
                child.waitUntilExit()
            }
        }

        func launch(_ tag: String) throws -> Process {
            let child = Process()
            let bundle = Bundle(for: SingleInstanceTests.self)
            child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            child.arguments = ["xctest", "-XCTest", "KritzTests.SingleInstanceTests/testContendingLaunchesAndRecovery", bundle.bundlePath]
            child.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(),
                                 "DYLD_FRAMEWORK_PATH": bundle.bundleURL.deletingLastPathComponent().path,
                                 "KRITZ_TEST_INSTANCE_DIR": dir.path, "KRITZ_TEST_INSTANCE_TAG": tag]
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            try child.run()
            children.append(child)
            return child
        }

        let a = try launch("a"), b = try launch("b")
        try wait(for: "both contenders") { ["a.ready", "b.ready"].allSatisfy { fm.fileExists(atPath: file($0).path) } }
        try Data().write(to: file("start"))
        try wait(for: "both lock results") { ["a", "b"].allSatisfy { fm.fileExists(atPath: file($0).path) } }
        let roles = try ["a", "b"].map { try String(contentsOf: file($0), encoding: .utf8) }
        XCTAssertEqual(roles.sorted(), ["duplicate", "owner"])
        let (tag, owner, duplicate) = roles[0] == "owner" ? ("a", a, b) : ("b", b, a)
        try wait(for: "handoff and duplicate exit") { fm.fileExists(atPath: file("\(tag).activated").path) && !duplicate.isRunning }
        XCTAssertEqual(duplicate.terminationStatus, 0)
        try Data().write(to: file("\(tag).quit"))
        try wait(for: "normal owner exit") { !owner.isRunning }
        XCTAssertEqual(owner.terminationStatus, 0)

        let next = try launch("next")
        try wait(for: "next launch") { fm.fileExists(atPath: file("next").path) }
        XCTAssertEqual(try String(contentsOf: file("next"), encoding: .utf8), "owner")
        XCTAssertEqual(kill(next.processIdentifier, SIGKILL), 0)
        try wait(for: "terminated owner") { !next.isRunning }
        var recovered = false
        try SingleInstance.run(at: file("instance.lock"), onActivate: {}) { recovered = true }
        XCTAssertTrue(recovered)
    }

    func testLockIOFailureDoesNotRunOwner() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("KritzTests-\(UUID())")
        let file = dir.appendingPathComponent("instance.lock")
        try fm.createDirectory(at: file, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        XCTAssertThrowsError(try SingleInstance.run(at: file, onActivate: {}) {
            XCTFail("Startup must not proceed without the lock")
        }) { error in
            XCTAssertEqual((error as NSError).domain, NSPOSIXErrorDomain)
            XCTAssertEqual((error as NSError).code, Int(EISDIR))
        }
    }
}
