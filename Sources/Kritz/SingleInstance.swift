import AppKit
import Darwin

enum SingleInstance {
    static func lockFile() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        // Intentionally independent of the executable path and the release/local bundle ID.
        return support.appendingPathComponent("Kritz/instance.lock")
    }

    static func run(at file: URL, onActivate: @escaping () -> Void, owner: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let center = DistributedNotificationCenter.default()
        let name = Notification.Name("com.johannesjacob.kritz.showRunningInstance")
        let channel = file.standardizedFileURL.path
        // Subscribe before competing: a simultaneous launcher can signal the winner
        // even before its main run loop starts. Only the owner runs the app.
        let observer = center.addObserver(forName: name, object: channel, queue: .main) { _ in onActivate() }
        var fd: Int32
        repeat {
            fd = open(file.path, O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        } while fd == -1 && errno == EINTR
        guard fd != -1 else {
            let code = errno
            center.removeObserver(observer)
            guard code == EWOULDBLOCK else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: file.path])
            }
            center.postNotificationName(name, object: channel, userInfo: nil, deliverImmediately: true)
            return
        }
        defer {
            center.removeObserver(observer)
            close(fd) // Never unlink the inode. The kernel releases the lock even after a crash.
        }
        try owner()
    }

    /// Old binaries can't join the lock. Defer only to a finished Kritz we can
    /// identify in this user's session; never send it a reopen/capture command.
    static func runningLegacyApp() -> NSRunningApplication? {
        for id in ["com.johannesjacob.kritz", "com.johannesjacob.kritz.local"] {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                guard app.processIdentifier != getpid(), app.isFinishedLaunching, !app.isTerminated,
                      let url = app.bundleURL, let info = Bundle(url: url)?.infoDictionary,
                      info["CFBundleIdentifier"] as? String == id, info["CFBundleExecutable"] as? String == "Kritz",
                      info["KritzUsesInstanceLock"] == nil else { continue }
                var process = proc_bsdinfo()
                let size = Int32(MemoryLayout.size(ofValue: process))
                if proc_pidinfo(app.processIdentifier, PROC_PIDTBSDINFO, 0, &process, size) == size,
                   process.pbi_uid == geteuid() { return app }
            }
        }
        return nil
    }
}
