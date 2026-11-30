import AppKit
import GitMateCore
import SwiftUI

/// The multi-line commit message (layout §(b)). While the message is GitMate's default, focus
/// entering the field selects it all, so typing replaces it; once the user edits it, it is
/// theirs and focus puts the caret at the end. It is an AppKit text view: SwiftUI's editor can't
/// set the selection on macOS 14.
struct MessageField: NSViewRepresentable {
    let item: RepoItem
    /// The window asked for focus here (a click in the sidebar, ⌘1–⌘9, ↩, an add).
    let wantsFocus: Bool
    /// Called once the field has taken focus.
    let tookFocus: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = MessageTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: HUDStyle.bodySize)
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: HUDStyle.Message.inset, height: HUDStyle.Message.inset)
        // A commit message is plain text: no smart quotes, dashes or replacements.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel(Strings.RepoView.messageLabel)

        let scrollView = NSScrollView()
        textView.frame = NSRect(origin: .zero, size: scrollView.contentSize)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? MessageTextView else { return }
        context.coordinator.item = item
        textView.isDefault = { [item] in item.draft.isDefault }
        textView.placeholder = item.draft.isDefault ? Strings.RepoView.messagePlaceholder : nil
        // The core rewrote the message (a default that follows the ticks, or one reset after a
        // commit). What the user types is already the draft, so it never comes back here.
        if textView.string != item.draft.text {
            textView.string = item.draft.text
            // Undo steps recorded for the old text would point past the new one. The field is
            // the window's only text that can be undone.
            textView.undoManager?.removeAllActions()
            if textView.window?.firstResponder === textView { textView.placeFocus() }
            textView.needsDisplay = true
        }
        textView.focusRequest = wantsFocus ? tookFocus : nil
        // After this update, once the view is in the window.
        Task { @MainActor in textView.takeRequestedFocus() }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var item: RepoItem?

        /// The user typed, pasted or deleted: the message is now theirs.
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            item?.editMessage(textView.string)
        }
    }
}

/// The text view inside `MessageField`.
final class MessageTextView: NSTextView {
    /// Whether the message is still GitMate's default.
    var isDefault: @MainActor () -> Bool = { false }
    /// Shown while the field is empty.
    var placeholder: String?
    /// Set while the window asks for focus here; called once focus is taken.
    var focusRequest: (@MainActor () -> Void)?

    /// Takes focus if the window asked for it and the field is in a window.
    func takeRequestedFocus() {
        guard let focusRequest, let window else { return }
        self.focusRequest = nil
        if window.firstResponder !== self { window.makeFirstResponder(self) }
        focusRequest()
    }

    /// The whole default message selected, or the caret after the user's own.
    func placeFocus() {
        if isDefault() {
            selectAll(nil)
        } else {
            setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeRequestedFocus()
    }

    /// Focus from the keyboard or the app (Tab, ⌘1–⌘9).
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { placeFocus() }
        return became
    }

    /// A click that brings focus in selects a default message whole, as Tab does; a click in a
    /// field that already has focus places the caret as usual.
    override func mouseDown(with event: NSEvent) {
        let hadFocus = window?.firstResponder === self
        super.mouseDown(with: event)
        if !hadFocus && isDefault() { selectAll(nil) }
    }

    /// Tab and ⇧Tab move focus on, as in any form, instead of typing a tab.
    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(sender)
    }

    /// Esc never clears or changes the message.
    override func cancelOperation(_ sender: Any?) {}

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let placeholder else { return }
        let origin = NSPoint(
            x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0), y: textContainerInset.height)
        NSAttributedString(
            string: placeholder,
            attributes: [
                .font: font ?? .systemFont(ofSize: HUDStyle.bodySize), .foregroundColor: NSColor.placeholderTextColor,
            ]
        ).draw(at: origin)
    }

    override func didChangeText() {
        super.didChangeText()
        // The placeholder comes and goes with the text.
        needsDisplay = true
    }
}
