import SwiftUI

struct DocumentSearchRequest: Equatable {
    let id: UUID
    let query: String
    let direction: Int
}

final class DocumentSearch: ObservableObject {
    @Published var isPresented = false
    @Published var query = "" {
        didSet { if query != oldValue { requestSearch() } }
    }
    @Published private(set) var request = DocumentSearchRequest(id: UUID(), query: "", direction: 0)
    @Published private(set) var focusID = UUID()
    @Published private(set) var count = 0
    @Published private(set) var current = 0
    @Published private(set) var isSearching = false
    @Published private(set) var error: String?

    var status: String {
        if let error { return error }
        if query.isEmpty { return "" }
        if isSearching { return "正在查找…" }
        return count == 0 ? "未找到匹配" : "\(current) / \(count)"
    }

    func show() {
        isPresented = true
        focusID = UUID()
        requestSearch()
    }

    func close() {
        isPresented = false
        requestSearch()
    }

    func move(_ direction: Int) {
        guard isPresented, !query.isEmpty else { return }
        requestSearch(direction: direction)
    }

    func refresh() { requestSearch() }

    func receive(id: String, count: Int, current: Int) {
        guard id == request.id.uuidString else { return }
        self.count = count
        self.current = current
        isSearching = false
        error = nil
    }

    func fail(id: UUID) {
        guard id == request.id else { return }
        isSearching = false
        error = "查找失败，请重新输入"
    }

    private func requestSearch(direction: Int = 0) {
        let activeQuery = isPresented ? query : ""
        if direction == 0 { count = 0; current = 0 }
        error = nil
        isSearching = !activeQuery.isEmpty
        request = DocumentSearchRequest(id: UUID(), query: activeQuery, direction: direction)
    }
}

struct DocumentSearchBar: View {
    @ObservedObject var search: DocumentSearch
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("在当前文档中查找", text: $search.query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    search.move(press.modifiers.contains(.shift) ? -1 : 1)
                    return .handled
                }
                .onExitCommand { search.close() }
            Text(search.status)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel("查找结果：\(search.status)")
            Button { search.move(-1) } label: {
                Image(systemName: "chevron.up")
            }
            .help("上一处（⇧⌘G）")
            .accessibilityLabel("上一处")
            .disabled(search.count == 0)
            Button { search.move(1) } label: {
                Image(systemName: "chevron.down")
            }
            .help("下一处（⌘G）")
            .accessibilityLabel("下一处")
            .disabled(search.count == 0)
            Button("完成") { search.close() }
        }
        .padding(10)
        .background(.bar)
        .onAppear { focused = true }
        .onChange(of: search.focusID) { _, _ in focused = true }
    }
}

private struct DocumentSearchFocusKey: FocusedValueKey {
    typealias Value = DocumentSearch
}

extension FocusedValues {
    var documentSearch: DocumentSearch? {
        get { self[DocumentSearchFocusKey.self] }
        set { self[DocumentSearchFocusKey.self] = newValue }
    }
}

struct DocumentSearchCommands: Commands {
    @FocusedValue(\.documentSearch) private var search

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("在文档中查找…") { search?.show() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(search == nil)
            Button("查找下一处") { search?.move(1) }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(search?.isPresented != true || search?.query.isEmpty != false)
            Button("查找上一处") { search?.move(-1) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(search?.isPresented != true || search?.query.isEmpty != false)
        }
    }
}
