import AppKit
import ShelfCore

/// An opt-in check run against the packaged app, also usable on Macs with
/// no development tools. Do not open the real shelf, menu bar or pasteboard.
@MainActor
enum InstallationCheck {
    static func run() throws {
        guard let icon = Bundle.main.url(forResource: "Baylet", withExtension: "icns"),
              NSImage(contentsOf: icon) != nil, let screen = NSScreen.main else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BayletCheck-" + UUID().uuidString)
        let shelf = try Shelf(directory: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("测试.txt")
        let data = Data("Baylet".utf8)
        try data.write(to: file)
        try shelf.add([file])
        let restored = try Shelf(directory: folder)
        let panel = ShelfPanel()
        panel.bothEdges = true
        for edge in EdgeMode.both.enabledEdges {
            panel.layoutContent(restored.entries, on: screen, at: screen.visibleFrame.midY, edge: edge)
            panel.drop.layoutSubtreeIfNeeded()
            guard panel.fileList.numberOfItems(inSection: 0) == 1 else { throw CocoaError(.fileReadCorruptFile) }
        }
        let settings = SettingsWindow()
        settings.pane.refresh(ShelfPreferences(defaults: .standard), login: .off)
        settings.pane.layoutSubtreeIfNeeded()
        guard settings.pane.choices.filter(\.selected).count == 1,
              let output = ExportBatch(restored.entries)?.files.first,
              try Data(contentsOf: output) == data else { throw CocoaError(.fileReadCorruptFile) }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        #if arch(arm64)
        let architecture = "arm64"
        #elseif arch(x86_64)
        let architecture = "x86_64"
        #else
        let architecture = "native"
        #endif
        print("Baylet \(version) · \(architecture) · installation OK")
    }
}
