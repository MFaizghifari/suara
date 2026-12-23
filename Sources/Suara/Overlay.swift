import AppKit

/// Floating "Dictating"-style pill: dark Liquid Glass (when the OS has
/// NSGlassEffectView; frosted fallback otherwise), label + optional SF
/// Symbol, and a live 5-bar waveform driven by the mic level.
final class Overlay {
    private let width: CGFloat = 310
    private let height: CGFloat = 40
    private let barCount = 5
    private let barWidth: CGFloat = 3.5
    private let barGap: CGFloat = 4
    private let barMin: CGFloat = 3.5
    private let barMax: CGFloat = 20
    private let levelFull: Float = 0.06

    private var panel: NSPanel?
    private var label: NSTextField!
    private var icon: NSImageView!
    private var bars: [NSView] = []
    private var levels: [Float]
    private var levelSource: () -> Float
    private var animationTimer: Timer?
    private var hideWorkItem: DispatchWorkItem?

    init(levelSource: @escaping () -> Float) {
        self.levelSource = levelSource
        self.levels = Array(repeating: 0, count: barCount)
    }

    // MARK: public API (thread-safe)

    func show(_ text: String, waveform: Bool = false, symbol: String? = nil) {
        DispatchQueue.main.async { self.showMain(text, waveform: waveform, symbol: symbol) }
    }

    func flash(_ text: String, seconds: Double = 1.5) {
        DispatchQueue.main.async {
            self.showMain(text, waveform: false, symbol: nil)
            let work = DispatchWorkItem { self.hideMain() }
            self.hideWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    func hide() {
        DispatchQueue.main.async { self.hideMain() }
    }

    // MARK: main-thread internals

    private func ensurePanel() {
        guard panel == nil else { return }
        let bounds = NSRect(x: 0, y: 0, width: width, height: height)
        let newPanel = NSPanel(
            contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        newPanel.level = .statusBar
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.ignoresMouseEvents = true
        newPanel.hasShadow = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Dark face over Liquid Glass on macOS 26; frosted fallback otherwise
        let host: NSView
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: bounds)
            glass.setValue(height / 2, forKey: "cornerRadius")
            let inner = NSView(frame: bounds)
            inner.wantsLayer = true
            inner.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
            inner.layer?.cornerRadius = height / 2
            glass.setValue(inner, forKey: "contentView")
            newPanel.contentView = glass
            host = inner
        } else {
            let effect = NSVisualEffectView(frame: bounds)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = height / 2
            effect.layer?.masksToBounds = true
            newPanel.contentView = effect
            host = effect
        }

        label = NSTextField(labelWithString: "")
        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.frame = NSRect(x: 20, y: (height - 18) / 2 - 1, width: width - 105, height: 18)
        host.addSubview(label)

        icon = NSImageView(
            frame: NSRect(x: 18, y: (height - 18) / 2, width: 18, height: 18))
        icon.contentTintColor = .white
        icon.isHidden = true
        host.addSubview(icon)

        let barsRight = width - 20
        for i in 0..<barCount {
            let x = barsRight - CGFloat(barCount - i) * (barWidth + barGap) + barGap
            let bar = NSView(
                frame: NSRect(x: x, y: (height - barMin) / 2, width: barWidth, height: barMin))
            bar.wantsLayer = true
            bar.layer?.backgroundColor = NSColor.systemGreen.cgColor
            bar.layer?.cornerRadius = barWidth / 2
            bar.isHidden = true
            host.addSubview(bar)
            bars.append(bar)
        }
        panel = newPanel
    }

    private func showMain(_ text: String, waveform: Bool, symbol: String?) {
        ensurePanel()
        hideWorkItem?.cancel()
        hideWorkItem = nil
        label.stringValue = text
        if let symbol,
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        {
            icon.image = image
            icon.isHidden = false
            label.frame.origin.x = 44
            label.frame.size.width = width - 44 - 85
        } else {
            icon.isHidden = true
            label.frame.origin.x = 20
            label.frame.size.width = width - 20 - 85
        }
        for bar in bars { bar.isHidden = !waveform }

        if let screen = activeScreen() {
            let frame = screen.frame
            let visible = screen.visibleFrame
            let x = frame.origin.x + (frame.width - width) / 2
            let y = visible.origin.y + visible.height - height - 6
            panel?.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel?.orderFrontRegardless()

        if waveform {
            startAnimation()
        } else {
            stopAnimation()
        }
    }

    private func hideMain() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        stopAnimation()
        panel?.orderOut(nil)
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
    }

    private func startAnimation() {
        guard animationTimer == nil else { return }
        animationTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) {
            [weak self] _ in
            self?.tick()
        }
    }

    private func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
    }

    private func tick() {
        levels.removeFirst()
        levels.append(min(1, levelSource() / levelFull))
        for (bar, level) in zip(bars, levels) {
            let h = barMin + (barMax - barMin) * CGFloat(level)
            bar.frame = NSRect(
                x: bar.frame.origin.x, y: (height - h) / 2, width: barWidth, height: h)
        }
    }
}
