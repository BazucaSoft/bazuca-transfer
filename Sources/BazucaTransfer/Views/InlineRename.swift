import AppKit
import BazucaDesign
import SwiftUI

/// Finder-style in-place name editor. It takes focus when it appears, selects
/// the name without its extension, commits on Return or when focus moves away,
/// cancels on Escape, and then hands focus back to the list it came from.
struct InlineRenameField: NSViewRepresentable {
    let name: String
    let isDirectory: Bool
    var fontSize = BZ.FontSize.body
    var alignment: NSTextAlignment = .left
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> RenameTextField {
        let field = RenameTextField(string: name)
        field.font = .systemFont(ofSize: fontSize)
        field.alignment = alignment
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.focusRingType = .exterior
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byClipping
        field.delegate = context.coordinator
        field.selectionLength = isDirectory ? name.utf16.count : Self.baseNameLength(name)
        return field
    }

    func updateNSView(_ field: RenameTextField, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ field: RenameTextField, coordinator: Coordinator) {
        // Removed without Return/Escape (e.g. the folder was reloaded): keep the edit.
        coordinator.finish(field, commit: true, restoreFocus: false)
    }

    /// "photo.final.jpg" → length of "photo.final"; names starting with a dot are kept whole.
    static func baseNameLength(_ name: String) -> Int {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, name.utf16.count > ext.utf16.count + 1 else { return name.utf16.count }
        return name.utf16.count - ext.utf16.count - 1
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineRenameField
        private var done = false

        init(_ parent: InlineRenameField) { self.parent = parent }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let field = control as? RenameTextField else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                finish(field, commit: true, restoreFocus: true)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                finish(field, commit: false, restoreFocus: true)
                return true
            default:
                return false
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            // Clicked elsewhere: Finder keeps the new name.
            guard let field = notification.object as? RenameTextField else { return }
            finish(field, commit: true, restoreFocus: false)
        }

        func finish(_ field: RenameTextField, commit: Bool, restoreFocus: Bool) {
            guard !done else { return }
            done = true
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if restoreFocus, let window = field.window, let previous = field.previousResponder {
                window.makeFirstResponder(previous)
            }
            let parent = parent
            DispatchQueue.main.async {
                if commit && !text.isEmpty && text != parent.name { parent.onCommit(text) } else { parent.onCancel() }
            }
        }
    }
}

final class RenameTextField: NSTextField {
    var selectionLength = 0
    /// Whatever had focus before editing started (the table or column).
    private(set) weak var previousResponder: NSResponder?
    private var started = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !started else { return }
        started = true
        // Wait a turn so the row has finished laying out.
        DispatchQueue.main.async { [weak self] in self?.beginEditing() }
    }

    private func beginEditing() {
        guard let window else { return }
        previousResponder = window.firstResponder
        guard window.makeFirstResponder(self), let editor = currentEditor() else { return }
        editor.selectedRange = NSRange(location: 0, length: min(selectionLength, stringValue.utf16.count))
    }
}
