import AppKit
import ShelfCore

/// Filter only the stored display names. Typing must never resolve a bookmark,
/// scan a directory, or request the contents of a cloud file.
struct ShelfSearch {
    private struct Name {
        let entry: Entry
        let file: String
        let folder: String
    }
    private var names: [Name] = []

    init(_ entries: [Entry] = []) {
        names = entries.map {
            Name(entry: $0, file: $0.lastURL.lastPathComponent,
                 folder: $0.lastURL.deletingLastPathComponent().lastPathComponent)
        }
    }

    func matches(_ input: String) -> [Entry] {
        let words = input.split(whereSeparator: \.isWhitespace).map(String.init)
        return names.compactMap { name in
            words.allSatisfy { name.file.localizedStandardContains($0) || name.folder.localizedStandardContains($0) }
                ? name.entry : nil
        }
    }
}

extension ShelfPanel: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard isSearching, !isExporting else { return }
        updateResults(keeping: [])
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard isSearching, !textView.hasMarkedText() else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)):
            selectFirstMatch()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finishSearch()
            return true
        default:
            return false
        }
    }

    func selectFirstMatch() {
        guard isSearching, let first = entries.first else { return }
        makeFirstResponder(fileList)
        focus([first.id])
    }
}
