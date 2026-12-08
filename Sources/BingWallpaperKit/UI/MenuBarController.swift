import AppKit

// OWNER: menu-ui task.

/// Owns the menu bar status item and renders `MenuState` as a menu.
@MainActor
public final class MenuBarController: NSObject, MenuBarControlling {
    public weak var delegate: MenuBarActionHandling?
    private var currentState = MenuState()

    public init(delegate: MenuBarActionHandling?) {
        self.delegate = delegate
        super.init()
    }

    public func update(_ state: MenuState) {
        currentState = state
    }

    public func debugMenuDescription() -> String {
        MenuBuilder.describe(MenuBuilder.items(for: currentState))
    }
}
