import AppKit

let delegate = AppDelegate()
do {
    try SingleInstance.run(at: SingleInstance.lockFile(), onActivate: delegate.revealRunningInstance) {
        if let legacy = SingleInstance.runningLegacyApp() {
            if !legacy.activate(options: []) { NSLog("Kritz is already running (pid %d)", legacy.processIdentifier) }
            return
        }
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(UserDefaults.standard.menuBarModeEnabled ? .accessory : .regular)
        app.run()
    }
} catch {
    NSLog("Kritz cannot acquire its single-instance lock: %@", error.localizedDescription)
    exit(EXIT_FAILURE)
}
