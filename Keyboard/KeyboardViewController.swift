import KeyboardCore
import UIKit

/// The keyboard extension's entry point. All drawing and typing lives in `KeyboardController`
/// (shared with the app's playground); this class connects it to the system.
final class KeyboardViewController: UIInputViewController, KeyboardHost {
    private lazy var controller = KeyboardController(
        document: ProxyTextDocument { [unowned self] in self.textDocumentProxy },
        host: self
    )

    /// The keyboard's view is the controller's view from the start. In other apps iOS places it
    /// in a container that sizes its contents by autoresizing, not Auto Layout, so the view must
    /// follow the container's width and height; left to Auto Layout alone it ends up 0 points
    /// wide and the keyboard shows blank. Its height constraint still sets the keyboard's height.
    override func loadView() {
        let inputView = controller.inputView
        inputView.translatesAutoresizingMaskIntoConstraints = true
        inputView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view = inputView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitVerticalSizeClass.self]) { (self: Self, _) in
            self.controller.environmentDidChange()
            self.controller.documentDidChange()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        controller.keyboardWillAppear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        controller.inputView.deliverEdgeTouchesAtOnce()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
    }

    /// Asks for typing on the outermost keys to come before any system gesture from the sides. The
    /// app being typed in may have the last word on this. Not the bottom: that would make going
    /// home take two swipes.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.left, .right] }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        controller.keyboardWillDisappear()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.controller.documentDidChange()
        }
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        controller.environmentDidChange()
        controller.documentDidChange()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        controller.documentDidChange()
    }

    // MARK: KeyboardHost
    // `needsInputModeSwitchKey`, `hasFullAccess` and `handleInputModeList(from:with:)` come
    // from UIInputViewController.

    var hostPrefersDarkKeyboard: Bool {
        switch textDocumentProxy.keyboardAppearance ?? .default {
        case .dark: true
        case .light: false
        default: traitCollection.userInterfaceStyle == .dark
        }
    }
}
