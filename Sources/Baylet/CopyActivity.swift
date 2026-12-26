import AppKit
import ShelfCore

/// A small file usually finishes before any progress UI is needed. A slower
/// copy gets its own cancellable window and never blocks the shelf or Finder.
@MainActor
final class CopyActivity: NSObject {
    let progress = Progress(totalUnitCount: -1)
    private let panel: NSPanel
    private let indicator = NSProgressIndicator()
    private let cancelButton = NSButton()
    private var timer: Timer?
    private let source: URL
    private let directory: URL

    init(source: URL, directory: URL) {
        self.source = source
        self.directory = directory
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 112),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.title = "保留独立副本"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.center()
        let name = caption(source.lastPathComponent, weight: .medium)
        name.frame = NSRect(x: 19, y: 77, width: 302, height: 21)
        name.toolTip = directory.path
        panel.contentView?.addSubview(name)
        indicator.frame = NSRect(x: 20, y: 51, width: 300, height: 18)
        indicator.minValue = 0
        indicator.maxValue = 1
        indicator.setAccessibilityLabel("复制进度")
        panel.contentView?.addSubview(indicator)
        cancelButton.bezelStyle = .rounded
        cancelButton.frame = NSRect(x: 230, y: 12, width: 95, height: 30)
        cancelButton.title = "取消"
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        panel.contentView?.addSubview(cancelButton)
    }

    func present() {
        update()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func update() {
        indicator.isIndeterminate = progress.totalUnitCount < 0
        if indicator.isIndeterminate { indicator.startAnimation(nil) }
        else { indicator.doubleValue = progress.fractionCompleted }
    }

    @objc func cancel() {
        progress.cancel()
        cancelButton.isEnabled = false
        cancelButton.title = "正在取消…"
    }

    func run() async throws -> URL {
        let start = ContinuousClock.now
        let tick = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if start.duration(to: .now) >= .milliseconds(320) { self?.present() }
            }
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
        defer {
            tick.invalidate()
            timer = nil
            panel.orderOut(nil)
        }
        let progress = progress, source = source, directory = directory
        return try await Task.detached(priority: .userInitiated) {
            try IndependentCopy.create(from: source, in: directory, progress: progress)
        }.value
    }
}
