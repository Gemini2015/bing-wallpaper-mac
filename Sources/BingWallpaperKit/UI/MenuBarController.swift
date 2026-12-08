import AppKit

// OWNER: menu-ui task.

/// Owns the menu bar status item and renders `MenuState` as a menu.
///
/// The menu is a pure projection of `MenuState`: every `update(_:)` rebuilds the
/// `NSMenu` from `MenuBuilder.items(for:)` and forwards clicks to
/// `MenuBarActionHandling`. The controller never opens a window, so the app can
/// stay a `LSUIElement` accessory application.
@MainActor
public final class MenuBarController: NSObject, MenuBarControlling {
    /// The controller currently installed in the menu bar. `ToastPresenter` uses
    /// it to anchor notices right below the status item, without extra wiring
    /// between the two objects.
    static weak var active: MenuBarController?

    /// Tool tip shown when hovering the status item.
    static let statusItemToolTip = "Bing Wallpaper"

    public weak var delegate: MenuBarActionHandling?

    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var currentState = MenuState()

    public init(delegate: MenuBarActionHandling?) {
        self.delegate = delegate
        super.init()
        MenuBarController.active = self
        installStatusItemIfNeeded()
        rebuildMenu()
    }

    // MARK: - MenuBarControlling

    public func update(_ state: MenuState) {
        currentState = state
        installStatusItemIfNeeded()
        rebuildMenu()
    }

    /// Plain-text dump of the *actual* `NSMenu` shown by the status item.
    ///
    /// This deliberately walks the live menu items (title, checked state,
    /// enabled state, action identifier) so `--dump-status-menu` verifies the
    /// real status item wiring rather than just the model used to build it.
    public func debugMenuDescription() -> String {
        ensureMenu()
        guard let menu else { return "" }
        return menu.items.map(Self.describe(menuItem:)).joined(separator: "\n")
    }

    /// Screen-space rectangle of the status item button, if it is on screen.
    /// Used by `ToastPresenter` to position notices under the menu bar icon.
    var statusItemScreenRect: NSRect? {
        guard let button = statusItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    // MARK: - Status item

    private func installStatusItemIfNeeded() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.isVisible = true
            statusItem = item
        }
        guard let button = statusItem?.button else { return }
        if button.image == nil {
            button.image = Self.statusItemImage()
        }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.toolTip = Self.statusItemToolTip
    }

    /// A template image so macOS tints it correctly in light and dark menu bars.
    private static func statusItemImage() -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        if let symbol = NSImage(systemSymbolName: "photo.on.rectangle", accessibilityDescription: statusItemToolTip) {
            let image = symbol.withSymbolConfiguration(configuration) ?? symbol
            image.isTemplate = true
            return image
        }
        let fallback = fallbackStatusItemImage()
        fallback.isTemplate = true
        return fallback
    }

    /// Hand-drawn fallback used only if the SF Symbol is unavailable.
    private static func fallbackStatusItemImage() -> NSImage {
        let size = NSSize(width: 18, height: 16)
        return NSImage(size: size, flipped: false) { rect in
            let frame = rect.insetBy(dx: 0.75, dy: 0.75)
            let outline = NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3)
            outline.lineWidth = 1.25
            NSColor.black.setStroke()
            outline.stroke()

            // Sun.
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: frame.minX + 2.4, y: frame.maxY - 5.2, width: 3.2, height: 3.2)).fill()

            // Mountain range at the bottom of the frame.
            let mountains = NSBezierPath()
            mountains.move(to: NSPoint(x: frame.minX + 1.4, y: frame.minY + 2.4))
            mountains.line(to: NSPoint(x: frame.midX - 1.8, y: frame.maxY - 6.4))
            mountains.line(to: NSPoint(x: frame.midX + 1.2, y: frame.minY + 2.4))
            mountains.line(to: NSPoint(x: frame.midX + 4.2, y: frame.maxY - 7.2))
            mountains.line(to: NSPoint(x: frame.maxX - 1.4, y: frame.minY + 2.4))
            mountains.close()
            mountains.fill()
            return true
        }
    }

    // MARK: - Menu

    private func ensureMenu() {
        if menu == nil {
            rebuildMenu()
        }
    }

    private func rebuildMenu() {
        let specs = MenuBuilder.items(for: currentState)
        let menu = NSMenu(title: AppInfo.name)
        // The model decides which rows are enabled; don't let the responder chain
        // re-enable disabled rows such as "Save Wallpaper…" with nothing to save.
        menu.autoenablesItems = false

        for spec in specs {
            switch spec.kind {
            case .separator:
                menu.addItem(.separator())

            case .info:
                let item = NSMenuItem(title: spec.title, action: nil, keyEquivalent: "")
                item.isEnabled = false
                item.toolTip = spec.toolTip
                menu.addItem(item)

            case .action(let action):
                let item = NSMenuItem(
                    title: spec.title,
                    action: #selector(handleActionMenuItem(_:)),
                    keyEquivalent: action == .quit ? "q" : ""
                )
                item.target = self
                item.representedObject = action.rawValue
                item.state = spec.isChecked ? .on : .off
                item.isEnabled = spec.isEnabled
                item.toolTip = spec.toolTip
                if action == .quit {
                    item.keyEquivalentModifierMask = [.command]
                }
                menu.addItem(item)
            }
        }

        self.menu = menu
        statusItem?.menu = menu
    }

    // MARK: - Actions

    @objc private func handleActionMenuItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = MenuAction(rawValue: raw) else { return }

        guard let delegate else {
            // Keep Quit working even if the delegate is gone.
            if action == .quit { NSApp.terminate(nil) }
            return
        }

        switch action {
        case .update:
            delegate.menuDidRequestUpdate()
        case .saveWallpaper:
            delegate.menuDidRequestSaveWallpaper()
        case .openCopyright:
            delegate.menuDidRequestOpenCopyrightLink()
        case .toggleLaunchAtLogin:
            // AppController persists the new value, so pass the inverted state.
            delegate.menuDidSetLaunchAtLogin(!currentState.launchAtLogin)
        case .toggleSyncLockScreen:
            delegate.menuDidSetSyncLockScreen(!currentState.syncLockScreen)
        case .quit:
            delegate.menuDidRequestQuit()
        }
    }

    // MARK: - Debug description

    private static func describe(menuItem item: NSMenuItem) -> String {
        if item.isSeparatorItem {
            return "---"
        }
        guard item.action != nil, let represented = item.representedObject as? String else {
            // Informational rows have no action; render them indented like
            // `MenuBuilder.describe` does.
            return "    \(item.title)"
        }
        var line = item.state == .on ? "[x] " : "[ ] "
        line += item.title
        line += "  <\(represented)>"
        if !item.isEnabled {
            line += "  (disabled)"
        }
        return line
    }
}
