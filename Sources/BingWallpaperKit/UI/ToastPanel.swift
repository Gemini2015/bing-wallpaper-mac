import AppKit

// OWNER: menu-ui task.

/// Small transient panel shown next to the menu bar icon.
///
/// This is the always-available notice path: it needs no notification
/// permissions, never becomes key or activates the app, and positions itself
/// below the status item (or in the top-right corner of the screen) so a short
/// confirmation is always visible.
@MainActor
public final class ToastPresenter {
    /// Toast width in points. Content wraps to the remaining width.
    private static let width: CGFloat = 320
    /// Minimum distance between the toast and the screen edges.
    private static let screenMargin: CGFloat = 8
    /// Gap between the status item and the toast.
    private static let anchorGap: CGFloat = 6

    private var panel: ToastPanel?
    private var visualEffect: NSVisualEffectView?
    private var dismissTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?

    public init() {}

    /// Shows a neutral "info" notice.
    public func show(title: String, message: String, duration: TimeInterval = 4.0) {
        show(kind: .info, title: title, message: message, duration: duration)
    }

    /// Shows a notice with a kind-specific icon, replacing any visible toast.
    public func show(kind: NoticeKind, title: String, message: String, duration: TimeInterval = 4.0) {
        let content = ToastContentView(kind: kind, title: title, message: message, width: Self.width)
        let size = NSSize(width: Self.width, height: content.preferredHeight)

        let panel = ensurePanel()
        guard let effect = visualEffect else { return }

        cleanupTask?.cancel()
        cleanupTask = nil

        // Resize the panel *before* installing the content: the visual effect
        // view is the window's content view, so installing a subview earlier
        // would let its autoresizing mask shrink the toast with the old size.
        panel.setContentSize(size)
        panel.setFrameOrigin(targetOrigin(for: size))

        // Replace the previous toast content (repeated notices reposition the
        // same panel rather than opening one panel per notice).
        for subview in effect.subviews {
            subview.removeFromSuperview()
        }
        content.frame = NSRect(origin: .zero, size: size)
        content.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        effect.maskImage = Self.roundingMask()
        panel.alphaValue = 1

        let wasVisible = panel.isVisible
        panel.orderFrontRegardless()
        if !wasVisible {
            // Gentle fade in; `orderFrontRegardless` already avoids activating
            // the app, and the panel cannot become key.
            panel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }

        scheduleDismiss(after: duration)
    }

    // MARK: - Panel

    private func ensurePanel() -> ToastPanel {
        if let panel {
            return panel
        }
        let panel = ToastPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.worksWhenModal = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.appearance = NSAppearance(named: .vibrantDark)

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: NSSize(width: Self.width, height: 90)))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.isEmphasized = true
        effect.autoresizingMask = [.width, .height]
        effect.maskImage = Self.roundingMask()
        panel.contentView = effect

        self.panel = panel
        self.visualEffect = effect
        return panel
    }

    /// Rounded-rectangle mask so the vibrancy layer has macOS notification style
    /// corners on every edge; the image is stretchable and rendered @2x for
    /// crisp corners on Retina displays.
    private static func roundingMask() -> NSImage {
        let radius = ToastContentView.cornerRadius
        let edge = radius * 2 + 2
        let pixelEdge = Int((edge * 2).rounded(.up))
        let image = NSImage(size: NSSize(width: edge, height: edge))
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelEdge,
            pixelsHigh: pixelEdge,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            rep.size = NSSize(width: edge, height: edge)
            let context = NSGraphicsContext(bitmapImageRep: rep)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            let bounds = NSRect(x: 0, y: 0, width: edge, height: edge)
            context?.cgContext.clear(CGRect(x: 0, y: 0, width: pixelEdge, height: pixelEdge))
            NSColor.black.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: - Positioning

    private func targetOrigin(for size: NSSize) -> NSPoint {
        if let anchor = MenuBarController.active?.statusItemScreenRect {
            // Directly below the menu bar icon, horizontally centered on it.
            let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }
                ?? NSScreen.main
                ?? NSScreen.screens.first
            let origin = NSPoint(
                x: anchor.midX - size.width / 2,
                y: anchor.minY - size.height - Self.anchorGap
            )
            return Self.clamped(origin, size: size, screen: screen)
        }

        // Fallback: top-right corner of the screen under the mouse pointer.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: visible.maxX - size.width - 16,
            y: visible.maxY - size.height - 12
        )
        return Self.clamped(origin, size: size, screen: screen)
    }

    /// Keeps the whole toast inside the screen's visible frame.
    private static func clamped(_ origin: NSPoint, size: NSSize, screen: NSScreen?) -> NSPoint {
        guard let visible = screen?.visibleFrame else { return origin }
        let margin = screenMargin
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - size.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - size.height - margin)
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    // MARK: - Dismissal

    private func scheduleDismiss(after duration: TimeInterval) {
        dismissTask?.cancel()
        let delay = UInt64(max(0.5, duration) * 1_000_000_000)
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            self.hide()
        }
    }

    private func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.26
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }
        cleanupTask?.cancel()
        cleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard let self, let current = self.panel, current.alphaValue < 0.05 else { return }
            current.orderOut(nil)
            current.alphaValue = 1
        }
    }
}

// MARK: - Panel

/// Borderless panel that can never become key or main, so showing a notice never
/// steals focus from the current app.
final class ToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Do not let AppKit push the toast around when it is positioned close to the
    /// menu bar; `ToastPresenter` clamps it to the visible frame itself.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

// MARK: - Toast content

/// Draws the icon, title and wrapped message of a toast with fixed light text
/// colors on top of the (dark) vibrancy material.
final class ToastContentView: NSView {
    static let cornerRadius: CGFloat = 14

    private enum Metrics {
        static let iconSize: CGFloat = 22
        static let horizontalPadding: CGFloat = 14
        static let verticalPadding: CGFloat = 13
        static let iconGap: CGFloat = 10
        static let titleMessageGap: CGFloat = 3
        static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        static let messageFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        static let titleLineLimit = 2
        static let messageLineLimit = 4
    }

    let kind: NoticeKind
    private let title: String
    private let message: String
    private let textWidth: CGFloat
    private let titleHeight: CGFloat
    private let messageHeight: CGFloat
    private(set) var preferredHeight: CGFloat

    init(kind: NoticeKind, title: String, message: String, width: CGFloat) {
        self.kind = kind
        self.title = title
        self.message = message

        let textWidth = max(60, width - Metrics.horizontalPadding * 2 - Metrics.iconSize - Metrics.iconGap)
        self.textWidth = textWidth
        self.titleHeight = title.isEmpty
            ? 0
            : Self.textHeight(title, font: Metrics.titleFont, width: textWidth, maximumLines: Metrics.titleLineLimit)
        self.messageHeight = message.isEmpty
            ? 0
            : Self.textHeight(message, font: Metrics.messageFont, width: textWidth, maximumLines: Metrics.messageLineLimit)

        let contentHeight = Metrics.verticalPadding * 2
            + titleHeight
            + (messageHeight > 0 ? Metrics.titleMessageGap + messageHeight : 0)
        self.preferredHeight = max(Metrics.iconSize + Metrics.verticalPadding * 2, contentHeight).rounded(.up)

        super.init(frame: NSRect(x: 0, y: 0, width: width, height: preferredHeight))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var titleAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: Metrics.titleFont,
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ]
    }

    private var messageAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: Metrics.messageFont,
            .foregroundColor: NSColor.white.withAlphaComponent(0.78),
            .paragraphStyle: paragraph
        ]
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current else { return }
        context.shouldAntialias = true
        context.imageInterpolation = .high

        // Hairline border and a faint top highlight: the rounded mask supplies
        // the actual corner clipping for the vibrancy material.
        let border = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: Self.cornerRadius - 0.5,
            yRadius: Self.cornerRadius - 0.5
        )
        border.lineWidth = 1
        NSColor.white.withAlphaComponent(0.14).setStroke()
        border.stroke()

        let top = bounds.maxY - Metrics.verticalPadding
        let textX = Metrics.horizontalPadding + Metrics.iconSize + Metrics.iconGap

        let iconRect = NSRect(
            x: Metrics.horizontalPadding,
            y: top - Metrics.iconSize,
            width: Metrics.iconSize,
            height: Metrics.iconSize
        )
        drawIcon(in: iconRect)

        var cursorY = top
        if titleHeight > 0 {
            let rect = NSRect(x: textX, y: cursorY - titleHeight, width: textWidth, height: titleHeight)
            (title as NSString).draw(
                with: rect,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: titleAttributes
            )
            cursorY -= titleHeight
        }
        if messageHeight > 0 {
            cursorY -= Metrics.titleMessageGap
            let rect = NSRect(x: textX, y: cursorY - messageHeight, width: textWidth, height: messageHeight)
            (message as NSString).draw(
                with: rect,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: messageAttributes
            )
        }
    }

    // MARK: - Icon

    private func drawIcon(in rect: NSRect) {
        let symbolName: String
        switch kind {
        case .success: symbolName = "checkmark.circle.fill"
        case .failure: symbolName = "exclamationmark.triangle.fill"
        case .info: symbolName = "info.circle.fill"
        }
        let tint: NSColor
        switch kind {
        case .success: tint = .systemGreen
        case .failure: tint = .systemOrange
        case .info: tint = .systemBlue
        }
        // Two palette colors: the filled circle in the tint color, the inner
        // glyph (check mark, exclamation mark, "i") in white so it stays legible.
        let configuration = NSImage.SymbolConfiguration(pointSize: Metrics.iconSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint, .white]))
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) {
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return
        }
        // Fallback: a tinted dot if the SF Symbol is unavailable.
        tint.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3)).fill()
    }

    // MARK: - Measurement

    /// Height of `text` wrapped to `width`, capped to `maximumLines`.
    private static func textHeight(_ text: String, font: NSFont, width: CGFloat, maximumLines: Int) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph
        ]
        let measured = (text as NSString).boundingRect(
            with: NSSize(width: width, height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let lineHeight = (font.ascender - font.descender + font.leading).rounded(.up)
        return min(measured.height.rounded(.up), lineHeight * CGFloat(maximumLines))
    }
}
