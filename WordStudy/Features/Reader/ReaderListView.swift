import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct ReaderListView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \ReadingDocument.createdAt, order: .reverse) private var docs: [ReadingDocument]

    @Binding var openFile: URL?
    @State private var importer = DocumentImporter()
    @State private var path: [UUID] = []
    @State private var showPDFPicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showScanner = false
    @State private var showPaste = false
    @State private var renaming: ReadingDocument?
    @State private var newTitle = ""

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if docs.isEmpty {
                    ContentUnavailableView {
                        Label("尚无文章", systemImage: "doc.text")
                    } description: {
                        Text("导入 PDF、图片或粘贴一段文字后，可以点击任意单词查看释义。")
                    } actions: {
                        importMenu { Text("导入文章") }
                            .buttonStyle(.borderedProminent)
                    }
                }
                ForEach(docs) { d in
                    NavigationLink(value: d.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title).lineLimit(2)
                            Text(subtitle(d)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        Button("重命名") {
                            newTitle = d.title
                            renaming = d
                        }
                        Button("删除", role: .destructive) { delete(d) }
                    }
                }
                .onDelete { idx in idx.map { docs[$0] }.forEach(delete) }
            }
            .navigationTitle("阅读")
            .navigationDestination(for: UUID.self) { id in
                if let d = docs.first(where: { $0.id == id }) {
                    DocumentReaderView(doc: d)
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    importMenu { Image(systemName: "plus") }
                        .accessibilityLabel("导入")
                }
            }
            .overlay { progressOverlay }
            .fileImporter(isPresented: $showPDFPicker, allowedContentTypes: [.pdf, .plainText]) { result in
                if case .success(let url) = result { importFile(url) }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 30, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                loadPhotos(items)
                photoItems = []
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScannerView { images in
                    showScanner = false
                    importer.importImages(images, title: "扫描 " + Self.stamp(), into: ctx, done: open)
                } onCancel: {
                    showScanner = false
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showPaste) {
                PasteTextView { title, text in
                    if let d = importer.importText(text, title: title, into: ctx) { open(d) }
                }
            }
            .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("标题", text: $newTitle)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    renaming?.title = newTitle
                    try? ctx.save()
                }
            }
            .alert("导入失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { importer.dismissError() } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
            .onChange(of: openFile) { _, url in
                if let url {
                    importFile(url)
                    openFile = nil
                }
            }
            .onAppear {
                if let url = openFile {
                    importFile(url)
                    openFile = nil
                }
            }
        }
    }

    private var failure: String? {
        if case .failed(let m) = importer.state { m } else { nil }
    }

    private func importMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            Button { showPDFPicker = true } label: { Label("从文件导入 PDF", systemImage: "doc") }
            Button { showPhotos = true } label: { Label("从相册导入图片", systemImage: "photo.on.rectangle") }
            if VNDocumentCameraViewController.isSupported {
                Button { showScanner = true } label: { Label("扫描纸质文稿", systemImage: "doc.viewfinder") }
            }
            Button { showPaste = true } label: { Label("粘贴文字", systemImage: "doc.on.clipboard") }
        } label: {
            label()
        }
        .disabled(importer.isWorking)
    }

    @ViewBuilder
    private var progressOverlay: some View {
        if case .working(let msg) = importer.state {
            VStack(spacing: 12) {
                ProgressView()
                Text(msg).font(.subheadline)
                Button("取消") { importer.cancel() }
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func subtitle(_ d: ReadingDocument) -> String {
        var parts = [d.kind.title, d.createdAt.formatted(date: .abbreviated, time: .omitted)]
        if d.pageCount > 1 { parts.append("\(d.pageCount) 页") }
        if d.ocrPages > 0 { parts.append("识别 \(d.ocrPages) 页") }
        return parts.joined(separator: " · ")
    }

    private func importFile(_ url: URL) {
        if url.pathExtension.lowercased() == "pdf" {
            importer.importPDF(url, into: ctx, done: open)
        } else {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if let d = importer.importText(text, title: url.deletingPathExtension().lastPathComponent, into: ctx) {
                open(d)
            }
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        Task {
            var images: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    images.append(img)
                }
            }
            importer.importImages(images, title: "图片 " + Self.stamp(), into: ctx, done: open)
        }
    }

    private func open(_ d: ReadingDocument) {
        path = [d.id]
    }

    private func delete(_ d: ReadingDocument) {
        FileStore.remove(d.fileName)
        ctx.delete(d)
        try? ctx.save()
    }

    static func stamp() -> String {
        Date.now.formatted(.dateTime.month().day().hour().minute())
    }
}

/// 粘贴一段文字。
struct PasteTextView: View {
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题（可留空）", text: $title)
                }
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 240)
                } footer: {
                    Text("段落之间空一行。")
                }
            }
            .navigationTitle("粘贴文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(title, text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("从剪贴板粘贴") {
                        if let s = UIPasteboard.general.string { text = s }
                    }
                }
            }
        }
    }
}

/// 系统的文档扫描（自动裁边、拉正）。
struct DocumentScannerView: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScannerView
        init(_ p: DocumentScannerView) { parent = p }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onFinish((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }

        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onCancel()
        }
    }
}
