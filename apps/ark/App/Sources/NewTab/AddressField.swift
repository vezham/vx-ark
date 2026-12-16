import SwiftUI
import UIKit
import Suggest

/// UIKit owns the typed text and selection. Preview the suggested suffix
/// separately so an asynchronous result can't replace a queued keystroke.
struct AddressField: UIViewRepresentable {
    var initialText: String
    var inline: InlineCompletion?
    /// Raise the keyboard with the sheet. Otherwise it waits for a tap on the field.
    var focusesOnAppear = true
    var placeholder: String
    /// Off while the field's trailing slot is showing something else.
    var showsClearButton = true
    var onTextChange: (_ typed: String, _ lastEditWasInsertion: Bool) -> Void
    var onSubmit: (_ fieldText: String) -> Void
    /// Hardware keyboard: Up/Down move through the suggestions (-1 / +1).
    var onMoveHighlight: (_ delta: Int) -> Void = { _ in }
    /// Hardware keyboard: Esc.
    var onEscape: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> KeyCommandField {
        let f = KeyCommandField()
        f.onArrow = { context.coordinator.parent.onMoveHighlight($0) }
        f.onEscape = { context.coordinator.parent.onEscape() }
        f.onCompletionEdit = { context.coordinator.parent.onTextChange($0, false) }
        f.text = initialText
        f.placeholder = placeholder
        f.font = .preferredFont(forTextStyle: .body)
        f.adjustsFontForContentSizeCategory = true
        f.keyboardType = .webSearch
        f.returnKeyType = .go
        f.autocapitalizationType = .none
        f.autocorrectionType = .no
        f.inlinePredictionType = .no
        f.spellCheckingType = .no
        f.smartInsertDeleteType = .no
        f.textContentType = .URL
        f.enablesReturnKeyAutomatically = true
        f.delegate = context.coordinator
        f.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // Raise the keyboard the moment the field is in a window, which is the start of the
        // sheet's presentation. UIKit then runs the keyboard animation alongside the sheet, so
        // the two arrive together (as in Safari), instead of the keyboard following it.
        f.focusOnFirstWindow = focusesOnAppear
        return f
    }

    func updateUIView(_ field: KeyCommandField, context: Context) {
        context.coordinator.parent = self
        let mode: UITextField.ViewMode = showsClearButton ? .whileEditing : .never
        if field.clearButtonMode != mode { field.clearButtonMode = mode }
        field.preview(inline)
    }

    /// Takes the width it's offered. A text field otherwise asks for the width of its text, and
    /// a long URL would push the whole sheet wider than the screen.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KeyCommandField, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: proposal.height ?? uiView.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: AddressField
        private var lastEditWasInsertion = true
        private var selectedOnFirstTap = false

        init(_ parent: AddressField) { self.parent = parent }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            let field = textField as? KeyCommandField
            // A hardware Backspace can reach the delegate before deleteBackward().
            if string.isEmpty, range.length == 1, NSMaxRange(range) == textField.text?.utf16.count,
               field?.dismissCompletion() == true { return false }
            field?.preview(nil)
            lastEditWasInsertion = !string.isEmpty
            return true
        }

        @objc func editingChanged(_ field: UITextField) {
            // Ignore intermediate IME composition (e.g. Japanese, Chinese input).
            guard field.markedTextRange == nil else { return }
            parent.onTextChange(field.text ?? "", lastEditWasInsertion)
        }

        func textFieldDidChangeSelection(_ textField: UITextField) {
            textField.setNeedsLayout()
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            // A tap puts the caret mid-address. Like the keyboard arriving with the sheet, it should
            // select the lot, so typing replaces it. After the tap has placed its caret.
            guard !parent.focusesOnAppear, !selectedOnFirstTap else { return }
            selectedOnFirstTap = true
            DispatchQueue.main.async { textField.selectAll(nil) }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            let completion = (textField as? KeyCommandField)?.visibleCompletion
            parent.onSubmit(completion?.fullText ?? textField.text ?? "")
            return false
        }

        func textFieldShouldClear(_ textField: UITextField) -> Bool {
            (textField as? KeyCommandField)?.preview(nil)
            parent.onTextChange("", false)
            return true
        }
    }
}

/// A text field that claims Up, Down, Tab and Esc from a hardware keyboard before UIKit's defaults
/// (which would jump the caret to the ends of the line, or move focus).
final class KeyCommandField: UITextField {
    /// One-shot: take focus (and select any existing text) as soon as we join a window.
    var focusOnFirstWindow = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard focusOnFirstWindow, window != nil else { return }
        focusOnFirstWindow = false
        becomeFirstResponder()
        if !(text ?? "").isEmpty { selectAll(nil) }
    }

    var onArrow: (Int) -> Void = { _ in }
    var onEscape: () -> Void = {}
    var onCompletionEdit: (String) -> Void = { _ in }
    private var suggestion: InlineCompletion?
    private lazy var suffix: UILabel = {
        let label = UILabel()
        label.isAccessibilityElement = false
        label.backgroundColor = tintColor.withAlphaComponent(0.18)
        label.isHidden = true
        addSubview(label)
        return label
    }()

    func preview(_ completion: InlineCompletion?) {
        guard suggestion != completion else { return }
        suggestion = completion
        setNeedsLayout()
    }

    private var completionAtCaret: InlineCompletion? {
        guard let suggestion, text == suggestion.typed, isFirstResponder, markedTextRange == nil,
              let selection = selectedTextRange, selection.isEmpty,
              offset(from: selection.end, to: endOfDocument) == 0 else { return nil }
        return suggestion
    }

    var visibleCompletion: InlineCompletion? {
        guard let completion = completionAtCaret, !suffix.isHidden else { return nil }
        return completion
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let completion = completionAtCaret else {
            suffix.isHidden = true
            return
        }
        let caret = caretRect(for: endOfDocument)
        let box = editingRect(forBounds: bounds)
        let width = box.maxX - caret.maxX
        suffix.isHidden = width < 12
        if suffix.font != font { suffix.font = font }
        if suffix.text != completion.completion { suffix.text = completion.completion }
        suffix.frame = CGRect(x: caret.maxX, y: caret.minY,
                              width: min(max(width, 0), suffix.intrinsicContentSize.width), height: caret.height)
    }

    override func deleteBackward() {
        if !dismissCompletion() { super.deleteBackward() }
    }

    func dismissCompletion() -> Bool {
        guard visibleCompletion != nil else { return false }
        preview(nil)
        onCompletionEdit(text ?? "")
        return true
    }

    @objc private func acceptCompletion() {
        guard let completion = visibleCompletion else { return }
        preview(nil)
        text = completion.fullText
        onCompletionEdit(completion.fullText)
    }

    private lazy var acceptRight: UIKeyCommand = {
        let command = UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(acceptCompletion))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }()

    private lazy var commands: [UIKeyCommand] = {
        let list = [
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(up)),
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(down)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape)),
            UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(acceptCompletion)),
        ]
        list.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return list
    }()

    override var keyCommands: [UIKeyCommand]? {
        (visibleCompletion == nil ? commands : commands + [acceptRight]) + (super.keyCommands ?? [])
    }

    @objc private func up() { onArrow(-1) }
    @objc private func down() { onArrow(1) }
    @objc private func escape() { onEscape() }
}
