import KeyboardCore
import UIKit

/// The keyboard extension's entry point. All drawing and typing lives in `KeyboardController`
/// (shared with the app's playground); this class connects it to the system.
final class KeyboardViewController: UIInputViewController, KeyboardHost {
    private lazy var controller = KeyboardController(
        document: ProxyTextDocument { [unowned self] in self.textDocumentProxy },
        host: self
    )

    override func viewDidLoad() {
        super.viewDidLoad()
        inputView = controller.inputView
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitVerticalSizeClass.self]) { (self: Self, _) in
            self.controller.environmentDidChange()
            self.controller.documentDidChange()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        controller.keyboardWillAppear()
    }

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
