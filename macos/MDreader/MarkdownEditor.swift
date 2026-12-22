import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A snapshot belongs to the file that was opened, even if the reader auto-reloads.
struct MarkdownDraft: Identifiable {
    let id = UUID()
    let documentID: UUID?
    let sourceURL: URL?
    let filename: String
    let original: String
    private let bom: Data

    init(documentID: UUID?, sourceURL: URL?, filename: String, original: String) {
        self.documentID = documentID
        self.sourceURL = sourceURL
        self.filename = filename
        self.original = original

        // Foundation strips the UTF-8 BOM when reading text. Snapshot just the
        // prefix so an external change to it during editing is also a conflict.
        let marker = Data([0xEF, 0xBB, 0xBF])
        if let sourceURL, let file = try? FileHandle(forReadingFrom: sourceURL) {
            defer { try? file.close() }
            bom = (try? file.read(upToCount: marker.count)) == marker ? marker : Data()
        } else {
            bom = Data()
        }
    }

    struct Conflict: LocalizedError {
        let path: String
        var errorDescription: String? {
            "源文件已被其他程序修改。请将草稿另存为其他文件，以保留两个版本。\n\(path)"
        }
    }

    func write(_ text: String, to url: URL) throws {
        // Resolve symlinks before atomic replacement so the link survives a save.
        let target = url.resolvingSymlinksInPath()
        if target == sourceURL?.resolvingSymlinksInPath() {
            let current = try Data(contentsOf: target)
            let body = current.dropFirst(bom.count)
            guard current.starts(with: bom), body.elementsEqual(original.utf8) else {
                throw Conflict(path: url.path)
            }
            if body.elementsEqual(text.utf8) { return }
        }
        var bytes = bom
        bytes.append(contentsOf: text.utf8)
        try bytes.write(to: target, options: .atomic)
    }
}

extension NSSavePanel {
    static func markdown(filename: String) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [
            UTType(exportedAs: "com.mdreader.markdown", conformingTo: .plainText)
        ]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = filename
        return panel
    }
}

struct MarkdownEditor: View {
    let draft: MarkdownDraft
    let onSave: (String, URL) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var confirmDiscard = false
    @State private var saveError: String?

    init(draft: MarkdownDraft, onSave: @escaping (String, URL) throws -> Void) {
        self.draft = draft
        self.onSave = onSave
        _text = State(initialValue: draft.original)
    }

    private var modified: Bool { !text.utf8.elementsEqual(draft.original.utf8) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "square.and.pencil").foregroundStyle(.secondary)
                Text(draft.filename)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(draft.sourceURL?.path ?? "保存时选择文件位置")
                if modified { Text("已修改").foregroundStyle(.secondary) }
                Spacer()
                Button("取消", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(draft.sourceURL == nil ? "另存为…" : "保存", action: saveDocument)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(14)
            Divider()
            MarkdownTextView(text: $text, save: saveDocument, cancel: cancel)
        }
        .frame(minWidth: 720, idealWidth: 760, minHeight: 360, idealHeight: 520)
        .interactiveDismissDisabled(modified)
        .alert("放弃未保存的修改？", isPresented: $confirmDiscard) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃修改", role: .destructive) { dismiss() }
        }
        .alert("无法保存 Markdown", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("另存为…") { saveAs() }
            Button("继续编辑", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private func cancel() {
        if modified { confirmDiscard = true } else { dismiss() }
    }

    private func saveDocument() {
        if let url = draft.sourceURL { save(to: url) } else { saveAs() }
    }

    private func saveAs() {
        let panel = NSSavePanel.markdown(filename: draft.filename)
        panel.directoryURL = draft.sourceURL?.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { save(to: url) }
    }

    private func save(to url: URL) {
        do {
            try onSave(text, url)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// Native undo and input methods, with Markdown punctuation left untouched.
struct MarkdownTextView: NSViewRepresentable {
    @Binding var text: String
    let save: () -> Void
    let cancel: () -> Void

    private final class TextView: NSTextView {
        var save: (() -> Void)?
        var cancel: (() -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
            if modifiers == .command {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "s":
                    save?()
                    return true
                case "w":
                    cancel?()
                    return true
                default: break
                }
            }
            return super.performKeyEquivalent(with: event)
        }

        override func cancelOperation(_ sender: Any?) { cancel?() }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            text.wrappedValue = editor.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    static func makeScrollView(text: String) -> NSScrollView {
        let scroll = TextView.scrollableTextView()
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        editor.textContainerInset = NSSize(width: 14, height: 14)
        editor.setAccessibilityLabel("Markdown 原文")
        editor.string = text
        return scroll
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = Self.makeScrollView(text: text)
        if let editor = scroll.documentView as? TextView {
            editor.delegate = context.coordinator
            editor.save = save
            editor.cancel = cancel
            DispatchQueue.main.async { editor.window?.makeFirstResponder(editor) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        // NSTextView owns the selection, undo stack and any in-progress IME composition.
        context.coordinator.text = $text
    }
}
