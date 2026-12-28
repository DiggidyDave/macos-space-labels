import AppKit
import Carbon.HIToolbox

/// Space names, keyed by the space's stable UUID.
struct NameStore {
    private let defaultsKey = "spaceNames"

    private var names: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:] }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// Copies settings saved under the pre-0.1.1 bundle identifier, once.
    static func migrateLegacySettings() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "migratedLegacySettings") == nil else { return }
        defaults.set(true, forKey: "migratedLegacySettings")
        guard let legacy = UserDefaults(suiteName: "local.spacelabels.SpaceLabels") else { return }
        for key in ["spaceNames", "labelDuration"] where defaults.object(forKey: key) == nil {
            if let value = legacy.object(forKey: key) { defaults.set(value, forKey: key) }
        }
    }

    func name(for key: String) -> String? { names[key] }

    func setName(_ name: String?, for key: String) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        names[key] = trimmed.isEmpty ? nil : trimmed
    }
}

/// A system-wide keyboard shortcut (Carbon hot keys need no special permissions).
final class HotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void

    init(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue().action()
                return noErr
            },
            1, &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers),
            EventHotKeyID(signature: OSType(0x5350_4C42), id: 1), // 'SPLB'
            GetApplicationEventTarget(), 0, &hotKeyRef
        )
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}

/// Popover with a single text field for naming the current space.
final class RenameViewController: NSViewController, NSTextFieldDelegate {
    var onCommit: ((String) -> Void)?
    var onCancel: (() -> Void)?

    private let field = NSTextField()
    private let initialName: String
    private let placeholder: String

    init(initialName: String, placeholder: String) {
        self.initialName = initialName
        self.placeholder = placeholder
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let title = NSTextField(labelWithString: "Name this space")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)

        let hint = NSTextField(labelWithString: "Return to save · Esc to cancel · empty to reset")
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor

        field.stringValue = initialName
        field.placeholderString = placeholder
        field.delegate = self
        field.target = self
        field.action = #selector(commit)

        let stack = NSStackView(views: [title, field, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        view = stack
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    @objc private func commit() { onCommit?(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel?()
            return true
        }
        return false
    }
}
