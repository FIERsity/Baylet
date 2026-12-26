import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    if CommandLine.arguments.dropFirst().elementsEqual(["--check-installation"]) {
        app.setActivationPolicy(.prohibited)
        do { try InstallationCheck.run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
        return
    }
    app.setActivationPolicy(.accessory)
    let delegate = Application()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
