import AppKit
import GitMateCore
import SwiftUI

/// The multi-line commit message, full width above the form footer (repo view v2). Whenever focus
/// enters it (↩ from the sidebar, Tab, a click) while the text is GitMate's default, it selects it
/// all, so typing replaces it; once the text is the user's own, it behaves as any Mac text field.
/// Esc sends focus back to the sidebar and keeps the text. It is an AppKit text view: SwiftUI's
/// editor can't set the selection on macOS 14.
struct MessageField: NSViewRepresentable {
    let item: RepoItem
    let selection: Selection

    func makeCoordinator() -> Coordinator { Coordinator(selection: selection) }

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
        let coordinator = context.coordinator
        textView.focusChanged = { coordinator.focusChanged($0) }
        textView.escape = { coordinator.selection.focusRequest = .sidebar }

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
            if textView.window?.firstResponder === textView && item.draft.isDefault { textView.selectAll(nil) }
            textView.needsDisplay = true
        }
        textView.wantsFocus = selection.focusRequest == .message
        // After this update, once the view is in the window.
        Task { @MainActor in textView.takeRequestedFocus() }
    }

    /// The field goes away (the last commit is done, the changes went away, Recent commits opened)
    /// while it has focus: focus goes back to the sidebar, its one home. Recent commits takes it
    /// itself.
    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard coordinator.hasFocus else { return }
        // After this update: the window's state isn't changed while SwiftUI updates the views.
        Task { @MainActor in
            coordinator.focusChanged(false)
            if !coordinator.selection.showsCommits { coordinator.selection.focusRequest = .sidebar }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let selection: Selection
        var item: RepoItem?
        private(set) var hasFocus = false

        init(selection: Selection) {
            self.selection = selection
        }

        func focusChanged(_ focused: Bool) {
            hasFocus = focused
            selection.messageHasFocus = focused
            if focused && selection.focusRequest == .message { selection.focusRequest = nil }
        }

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
    /// The window asks for focus here (↩ in the sidebar, Recent commits closing).
    var wantsFocus = false
    /// Told when focus comes in or goes out, for the hint bar.
    var focusChanged: @MainActor (Bool) -> Void = { _ in }
    /// Esc: back to the sidebar.
    var escape: @MainActor () -> Void = {}

    /// Takes focus if the window asks for it and the field is in a window.
    func takeRequestedFocus() {
        guard wantsFocus, let window else { return }
        wantsFocus = false
        if window.firstResponder !== self { window.makeFirstResponder(self) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeRequestedFocus()
    }

    /// Focus came in (↩, Tab, ⇧Tab, a click): a default message is selected whole; the user's own
    /// keeps its selection, as in any text field.
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            if isDefault() { selectAll(nil) }
            focusChanged(true)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { focusChanged(false) }
        return resigned
    }

    /// A click that brings focus in selects a default message whole; in the user's own text, or a
    /// field that already has focus, it places the caret as usual.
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

    /// Esc sends focus back to the sidebar. It never clears or changes the message.
    override func cancelOperation(_ sender: Any?) {
        escape()
    }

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
