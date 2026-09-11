import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var model: ReaderModel
    @Environment(\.openWindow) private var openWindow
    @State private var pathActionError: LibrarySourcePathError?

    private var grouped: [(DayBucket, [DocInfo])] {
        let now = Date()
        let groups = Dictionary(grouping: model.filteredDocs) { DateBuckets.bucket($0.openedAt, now: now) }
        return DayBucket.allCases
            .map { ($0, groups[$0] ?? []) }
            .filter { !$0.1.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            if model.docs.isEmpty {
                emptyState
            } else {
                docList
            }
        }
        .alert(item: $pathActionError) { error in
            Alert(
                title: Text("无法完成路径操作"),
                message: Text(error.localizedDescription),
                dismissButton: .cancel(Text("好"))
            )
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索", text: $model.query)
                .textFieldStyle(.plain)
                .submitLabel(.done)
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(8)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "tray")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text("还没有缓存的文档").foregroundStyle(.secondary)
            Text("打开或拖入 .md 文件即自动缓存")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var docList: some View {
        List {
            ForEach(grouped, id: \.0) { bucket, docs in
                Section(bucket.title) {
                    ForEach(docs) { doc in
                        docRow(for: doc)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func docRow(for doc: DocInfo) -> some View {
        DocRow(doc: doc, isSelected: doc.id == model.selectedDocID)
            .contentShape(Rectangle())
            .onTapGesture { model.openCached(doc) }
            .contextMenu { contextMenuItems(for: doc) }
    }

    @ViewBuilder
    private func contextMenuItems(for doc: DocInfo) -> some View {
        Button {
            WindowTabber.openDocAsTab(id: doc.id, source: model.documentWindow, using: openWindow)
        } label: {
            Text("在新 tab 中打开")
        }
        Divider()
        Button {
            copyPath(for: doc)
        } label: {
            Label("复制路径", systemImage: "doc.on.doc")
        }
        .disabled(!hasSourcePath(doc))
        Button {
            openLocation(for: doc)
        } label: {
            Label("在 Finder 中显示", systemImage: "folder")
        }
        .disabled(!hasSourcePath(doc))
        Divider()
        Button {
            model.refreshDoc(doc)
        } label: {
            Text("从原文件刷新")
        }
        .disabled(!canRefresh(doc))
        Button {
            model.toggleFavorite(id: doc.id)
        } label: {
            HStack {
                Image(systemName: doc.favorite ? "star.slash" : "star")
                Text(doc.favorite ? "取消收藏" : "收藏")
            }
        }
        Button(role: .destructive) {
            model.deleteDoc(id: doc.id)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private func hasSourcePath(_ doc: DocInfo) -> Bool {
        LibraryPathActions.sourceURL(for: doc.sourceURI) != nil
    }

    private func copyPath(for doc: DocInfo) {
        if case .failure(let error) = LibraryPathActions.copyPath(for: doc.sourceURI) {
            pathActionError = error
        }
    }

    private func openLocation(for doc: DocInfo) {
        if case .failure(let error) = LibraryPathActions.openLocation(for: doc.sourceURI) {
            pathActionError = error
        }
    }

    private func canRefresh(_ doc: DocInfo) -> Bool {
        guard let path = doc.sourceURI else { return false }
        return FileManager.default.fileExists(atPath: path)
    }
}

struct DocRow: View {
    let doc: DocInfo
    let isSelected: Bool

    private var sourcePath: String? {
        LibraryPathActions.displayPath(for: doc.sourceURI)
    }

    var body: some View {
        HStack(spacing: 8) {
            if doc.favorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                    .font(.caption)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.title)
                    .lineLimit(1)
                    .font(.body)
                Text(sourcePath ?? "仅缓存副本")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .help(sourcePath ?? "此记录没有源文件路径")
                Text(DateBuckets.format(doc.openedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 3)
        .background(
            isSelected ? Color.accentColor.opacity(0.15) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
    }
}
