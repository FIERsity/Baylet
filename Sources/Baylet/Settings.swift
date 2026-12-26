import AppKit
import ShelfCore

struct ShelfPreferences {
    let defaults: UserDefaults

    var edge: EdgeMode {
        get { EdgeMode(stored: defaults.string(forKey: "edge")) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "edge") }
    }
    var height: GripHeight {
        get { GripHeight(stored: defaults.string(forKey: "gripHeight")) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "gripHeight") }
    }
    var grid: Bool {
        get { defaults.bool(forKey: "grid") }
        nonmutating set { defaults.set(newValue, forKey: "grid") }
    }
    var removeAfterCopy: Bool {
        get { defaults.bool(forKey: "removeAfterCopy") }
        nonmutating set { defaults.set(newValue, forKey: "removeAfterCopy") }
    }
    var shortcut: Bool {
        get { defaults.bool(forKey: "shortcut") }
        nonmutating set { defaults.set(newValue, forKey: "shortcut") }
    }
}

extension EdgeMode {
    var title: String {
        switch self {
        case .left: "左侧"
        case .right: "右侧"
        case .both: "两侧"
        }
    }
}

enum SettingsChange: Equatable {
    case edge(EdgeMode), height(GripHeight), grid(Bool)
    case removeAfterCopy(Bool), shortcut(Bool), login(Bool)
}

enum LoginState { case off, on, needsApproval }

/// Native button tracking and keyboard focus, with a small live desktop preview.
final class EdgeChoice: NSButton {
    let mode: EdgeMode
    private var height = GripHeight.lower
    private(set) var selected = false

    init(_ mode: EdgeMode, x: CGFloat) {
        self.mode = mode
        super.init(frame: NSRect(x: x, y: 43, width: 132, height: 99))
        title = mode.title
        isBordered = false
        setButtonType(.momentaryChange)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel("停靠在" + mode.title)
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(selection: EdgeMode, height: GripHeight) {
        self.height = height
        selected = selection == mode
        setAccessibilityValue(NSNumber(value: selected))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let desktop = NSRect(x: 10, y: 6, width: 112, height: 65)
        let clip = NSBezierPath(roundedRect: desktop, xRadius: 7, yRadius: 7)
        let night = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        let sky = night ? [0x20376c, 0x7666a5, 0xf7b497] : [0x669dea, 0xc0dafb, 0xffd7b5]
        NSGradient(colors: sky.map(color))?.draw(in: desktop, angle: 90)
        NSColor.white.withAlphaComponent(0.78).setFill()
        NSBezierPath(ovalIn: NSRect(x: 81, y: 21, width: 11, height: 11)).fill()
        let hills = night ? [0x535783, 0x363d66, 0x1a2d55, 0x0a1832] : [0x9ebddb, 0x719bcc, 0x467cba, 0x27558c]
        for (index, shade) in hills.enumerated() {
            let y = CGFloat(32 + index * 9)
            let wave = NSBezierPath()
            let sign: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            wave.move(to: NSPoint(x: 0, y: 80))
            wave.line(to: NSPoint(x: 0, y: y - 8 * sign))
            wave.curve(to: NSPoint(x: 132, y: y + 4 * sign),
                       controlPoint1: NSPoint(x: 55, y: y - 8 * sign),
                       controlPoint2: NSPoint(x: 65, y: y + 23 * sign))
            wave.line(to: NSPoint(x: 132, y: 80))
            wave.close()
            color(shade).setFill()
            wave.fill()
        }
        let y = desktop.minY + desktop.maxY - height.anchor(in: desktop.insetBy(dx: 0, dy: 7))
        for side in mode.enabledEdges {
            let x = side == .left ? desktop.minX : desktop.maxX
            let bubble = NSBezierPath(ovalIn: NSRect(x: x - 9, y: y - 9, width: 18, height: 18))
            NSColor.white.withAlphaComponent(0.76).setFill()
            bubble.fill()
            NSColor.white.setStroke()
            bubble.lineWidth = 1.5
            bubble.stroke()
        }
        if isHighlighted {
            NSColor.black.withAlphaComponent(0.13).setFill()
            clip.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.12).setStroke()
        clip.stroke()
        if selected {
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(roundedRect: desktop.insetBy(dx: -3, dy: -3), xRadius: 10, yRadius: 10)
            ring.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 3.5 : 2.5
            ring.stroke()
        }
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: selected ? .medium : .regular),
            .foregroundColor: NSColor.labelColor
        ]
        let width = (title as NSString).size(withAttributes: style).width
        (title as NSString).draw(at: NSPoint(x: (bounds.midX - width / 2).rounded(), y: 78), withAttributes: style)
    }
}

final class SettingsPane: FlippedView {
    let choices = EdgeMode.allCases.enumerated().map { EdgeChoice($1, x: CGFloat(33 + $0 * 132)) }
    let heightControl = NSSegmentedControl(labels: ["靠上", "居中", "靠下"], trackingMode: .selectOne,
                                           target: nil, action: nil)
    let viewControl = NSSegmentedControl(labels: ["列表", "网格"], trackingMode: .selectOne,
                                         target: nil, action: nil)
    let removeSwitch = NSSwitch()
    let shortcutSwitch = NSSwitch()
    let loginSwitch = NSSwitch()
    private let approval = NSButton(title: "前往系统设置…", target: nil, action: nil)
    var onChange: ((SettingsChange) -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 462, height: 469))
        func label(_ text: String, at y: CGFloat, heading: Bool = false, note: Bool = false) {
            let field = caption(text, size: note ? 11 : 13, weight: heading ? .semibold : .regular,
                                color: note ? .secondaryLabelColor : .labelColor)
            field.frame = NSRect(x: heading ? 23 : 34, y: y, width: 265, height: 19)
            addSubview(field)
        }
        label("停靠位置", at: 10, heading: true)
        for choice in choices {
            choice.target = self
            choice.action = #selector(chooseEdge(_:))
            addSubview(choice)
        }
        label("停靠高度", at: 161)
        label("暂存区", at: 211, heading: true)
        label("显示方式", at: 247)
        label("拖出成功后移除记录", at: 288)
        label("原文件会留在原处。", at: 307, note: true)
        label("通用", at: 351, heading: true)
        label("全局快捷键", at: 385)
        label("登录时启动", at: 427)
        let keys = caption("⌃⌥B", size: 13, weight: .medium, color: .secondaryLabelColor)
        keys.alignment = .right
        keys.frame = NSRect(x: 295, y: 385, width: 65, height: 20)
        keys.toolTip = "Control + Option + B"
        addSubview(keys)

        for (control, title, y) in [(heightControl, "停靠高度", 155), (viewControl, "显示方式", 241)] {
            let width = 58 * control.segmentCount + 6
            control.frame = NSRect(x: 428 - width, y: y, width: width, height: 30)
            control.setAccessibilityLabel(title)
            control.target = self
            control.action = #selector(segmentChanged(_:))
            addSubview(control)
        }
        for (control, title, y) in [(removeSwitch, "拖出成功后移除记录", 306),
                                    (shortcutSwitch, "全局快捷键 ⌃⌥B", 394),
                                    (loginSwitch, "登录时启动", 436)] {
            control.sizeToFit()
            control.frame.origin = NSPoint(x: 428 - control.frame.width, y: CGFloat(y) - control.frame.height / 2)
            control.setAccessibilityLabel(title)
            control.target = self
            control.action = #selector(switchChanged(_:))
            addSubview(control)
        }
        approval.frame = NSRect(x: 299, y: 420, width: 135, height: 32)
        approval.target = self
        approval.action = #selector(openApproval)
        approval.isHidden = true
        addSubview(approval)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        for (y, h, divider) in [(34, 159, 147), (234, 100, 278), (374, 82, 415)] {
            let box = NSBezierPath(roundedRect: NSRect(x: 20, y: y, width: 422, height: h), xRadius: 12, yRadius: 12)
            NSColor.controlBackgroundColor.withAlphaComponent(0.52).setFill()
            box.fill()
            NSColor.separatorColor.setStroke()
            box.lineWidth = 0.5
            box.stroke()
            NSColor.separatorColor.setFill()
            NSRect(x: 34, y: CGFloat(divider), width: 394, height: 0.5).fill()
        }
    }

    func refresh(_ preferences: ShelfPreferences, login: LoginState) {
        for choice in choices { choice.update(selection: preferences.edge, height: preferences.height) }
        heightControl.selectedSegment = GripHeight.allCases.firstIndex(of: preferences.height) ?? 2
        viewControl.selectedSegment = preferences.grid ? 1 : 0
        removeSwitch.state = preferences.removeAfterCopy ? .on : .off
        shortcutSwitch.state = preferences.shortcut ? .on : .off
        loginSwitch.state = login == .on ? .on : .off
        loginSwitch.isHidden = login == .needsApproval
        approval.isHidden = !loginSwitch.isHidden
    }

    @objc private func chooseEdge(_ sender: EdgeChoice) { onChange?(.edge(sender.mode)) }
    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard index >= 0, index < sender.segmentCount else { return }
        if sender === heightControl { onChange?(.height(GripHeight.allCases[index])) }
        else { onChange?(.grid(index == 1)) }
    }
    @objc private func switchChanged(_ sender: NSSwitch) {
        let enabled = sender.state == .on
        if sender === removeSwitch { onChange?(.removeAfterCopy(enabled)) }
        else if sender === shortcutSwitch { onChange?(.shortcut(enabled)) }
        else { onChange?(.login(enabled)) }
    }
    @objc private func openApproval() { onChange?(.login(true)) }
}

final class SettingsWindow: NSWindow {
    let pane = SettingsPane()
    var onFocus: (() -> Void)?

    init() {
        super.init(contentRect: pane.bounds, styleMask: [.titled, .closable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = "Baylet 设置"
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace]
        contentView = pane
        center()
    }

    override func becomeKey() {
        super.becomeKey()
        onFocus?()
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
