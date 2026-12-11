import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// 导入一份试卷：选原卷、选答案，识别后进确认页核对答案表。
struct ExamImportView: View {
    enum Target { case paper, answer }
    enum AnswerSource: Int, CaseIterable, Identifiable {
        case inPaper, file, photos, paste
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .inPaper: "在试卷末尾"
            case .file: "单独的 PDF"
            case .photos: "图片或扫描"
            case .paste: "粘贴文字"
            }
        }
    }

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \AudioItem.createdAt, order: .reverse) private var audios: [AudioItem]

    @State private var title = ""
    @State private var paperPDF: String?          // FileStore 文件名
    @State private var paperImages: [UIImage] = []
    @State private var answerSource: AnswerSource = .inPaper
    @State private var answerPDF: String?
    @State private var answerImages: [UIImage] = []
    @State private var answerPaste = ""
    @State private var audioId: UUID?

    @State private var target: Target = .paper
    @State private var showFile = false
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showScanner = false

    @State private var working: String?
    @State private var task: Task<Void, Never>?
    @State private var errorText: String?
    @State private var draft: DraftPaper?

    var body: some View {
        NavigationStack {
            Form {
                Section("标题") {
                    TextField("例如：2024 年 6 月四级第一套", text: $title)
                }
                Section {
                    sourceButtons(.paper)
                    if let paperPDF {
                        Label(paperPDF.hasSuffix("pdf") ? "已选 PDF" : "已选文件", systemImage: "doc.fill")
                    } else if !paperImages.isEmpty {
                        Label("已选 \(paperImages.count) 张图片", systemImage: "photo.fill")
                    }
                } header: {
                    Text("试卷")
                }
                Section {
                    Picker("答案位置", selection: $answerSource) {
                        ForEach(AnswerSource.allCases) { Text($0.title).tag($0) }
                    }
                    switch answerSource {
                    case .inPaper:
                        EmptyView()
                    case .file, .photos:
                        sourceButtons(.answer)
                        if answerPDF != nil {
                            Label("已选 PDF", systemImage: "doc.fill")
                        } else if !answerImages.isEmpty {
                            Label("已选 \(answerImages.count) 张图片", systemImage: "photo.fill")
                        }
                    case .paste:
                        TextEditor(text: $answerPaste)
                            .frame(minHeight: 120)
                    }
                } header: {
                    Text("答案")
                } footer: {
                    Text("能识别的写法：1. A、1、B、(1) C、1-5 ABCDA、21. ABD 等。识别后可以逐题核对与修改。")
                }
                if !audios.isEmpty {
                    Section {
                        Picker("听力音频", selection: $audioId) {
                            Text("无").tag(UUID?.none)
                            ForEach(audios) { Text($0.title).tag(UUID?.some($0.id)) }
                        }
                    } footer: {
                        Text("关联后，做题时答题卡上方显示播放条。音频在「听力」中导入。")
                    }
                }
                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red).font(.footnote)
                    }
                }
            }
            .navigationTitle("导入试卷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        task?.cancel()
                        FileStore.remove(paperPDF)
                        FileStore.remove(answerPDF)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("识别") { recognize() }
                        .disabled(working != nil || (paperPDF == nil && paperImages.isEmpty))
                }
            }
            .overlay {
                if let working {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(working).font(.subheadline)
                        Button("取消") {
                            task?.cancel()
                            self.working = nil
                        }
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .fileImporter(isPresented: $showFile, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result, let name = try? FileStore.importFile(from: url) else { return }
                switch target {
                case .paper:
                    FileStore.remove(paperPDF)
                    paperPDF = name
                    paperImages = []
                    if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
                case .answer:
                    FileStore.remove(answerPDF)
                    answerPDF = name
                    answerImages = []
                }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 40, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                let t = target
                photoItems = []
                Task {
                    var imgs: [UIImage] = []
                    for item in items {
                        if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                            imgs.append(img)
                        }
                    }
                    setImages(imgs, for: t)
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScannerView { imgs in
                    showScanner = false
                    setImages(imgs, for: target)
                } onCancel: {
                    showScanner = false
                }
                .ignoresSafeArea()
            }
            .navigationDestination(item: $draft) { d in
                AnswerKeyEditor(draft: d) { final in save(final) }
            }
        }
    }

    @ViewBuilder
    private func sourceButtons(_ t: Target) -> some View {
        Button {
            target = t
            showFile = true
        } label: {
            Label("选择 PDF", systemImage: "doc")
        }
        Button {
            target = t
            showPhotos = true
        } label: {
            Label("从相册选择图片", systemImage: "photo.on.rectangle")
        }
        if VNDocumentCameraViewController.isSupported {
            Button {
                target = t
                showScanner = true
            } label: {
                Label("扫描纸质试卷", systemImage: "doc.viewfinder")
            }
        }
    }

    private func setImages(_ imgs: [UIImage], for t: Target) {
        guard !imgs.isEmpty else { return }
        switch t {
        case .paper:
            FileStore.remove(paperPDF)
            paperPDF = nil
            paperImages = imgs
        case .answer:
            FileStore.remove(answerPDF)
            answerPDF = nil
            answerImages = imgs
        }
    }

    private func recognize() {
        errorText = nil
        working = "正在识别试卷"
        let pdf = paperPDF
        let imgs = paperImages.compactMap { ExamImageTools.upright($0) }
        let source = answerSource
        let aPDF = answerPDF
        let aImgs = answerImages.compactMap { ExamImageTools.upright($0) }
        let paste = answerPaste
        task = Task {
            do {
                let paperText: [String]
                if let pdf {
                    let url = FileStore.url(pdf)
                    paperText = try await Task.detached { try await TextExtractor.pdf(at: url).paragraphs }.value
                } else {
                    paperText = try await Task.detached { try await TextExtractor.images(imgs).paragraphs }.value
                }
                working = "正在识别答案"
                let joined = paperText.joined(separator: "\n\n")
                var answerText = ""
                switch source {
                case .inPaper:
                    answerText = AnswerKey.trailingKeySection(joined) ?? ""
                case .file:
                    if let aPDF {
                        let url = FileStore.url(aPDF)
                        answerText = try await Task.detached { try await TextExtractor.pdf(at: url).paragraphs }.value
                            .joined(separator: "\n")
                    }
                case .photos:
                    if let aPDF {
                        let url = FileStore.url(aPDF)
                        answerText = try await Task.detached { try await TextExtractor.pdf(at: url).paragraphs }.value
                            .joined(separator: "\n")
                    } else if !aImgs.isEmpty {
                        answerText = try await Task.detached { try await TextExtractor.images(aImgs).paragraphs }.value
                            .joined(separator: "\n")
                    }
                case .paste:
                    answerText = paste
                }
                let key = AnswerKey.parse(answerText)
                working = nil
                draft = DraftPaper(title: title.isEmpty ? "试卷 " + Date.now.formatted(date: .abbreviated, time: .shortened) : title,
                                   paperText: joined, answerText: answerText, key: key,
                                   count: key.keys.max() ?? 0)
            } catch is CancellationError {
                working = nil
            } catch {
                working = nil
                errorText = error.localizedDescription
            }
        }
    }

    private func save(_ d: DraftPaper) {
        var files: [String] = []
        if let paperPDF {
            files = [paperPDF]
        } else {
            files = paperImages.compactMap { $0.jpegData(compressionQuality: 0.8).flatMap { try? FileStore.save($0, ext: "jpg") } }
        }
        let p = ExamPaper(title: d.title, paperFiles: files, paperIsPDF: paperPDF != nil, paperText: d.paperText,
                          answerText: d.answerText, key: d.key.filter { !$0.value.isEmpty }, questionCount: d.count)
        p.audioId = audioId
        ctx.insert(p)
        try? ctx.save()
        // 单独的答案文件识别完就不用了，文字已经存在 answerText 里
        FileStore.remove(answerPDF)
        dismiss()
    }
}

/// 确认页编辑的草稿。
@Observable
final class DraftPaper: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var paperText: String
    var answerText: String
    var key: [Int: String]
    var count: Int

    init(title: String, paperText: String, answerText: String, key: [Int: String], count: Int) {
        self.title = title
        self.paperText = paperText
        self.answerText = answerText
        self.key = key
        self.count = count
    }

    static func == (a: DraftPaper, b: DraftPaper) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum ExamImageTools {
    /// 让照片文字朝上（相机照片带方向信息）。
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let longest = max(image.size.width, image.size.height)
        let scale = longest > 3000 ? 3000 / longest : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }
}

/// 答案表确认与修改。导入时和之后在试卷详情里都用它。
struct AnswerKeyEditor: View {
    @Bindable var draft: DraftPaper
    var saveTitle = "保存试卷"
    let onSave: (DraftPaper) -> Void

    @State private var showRaw = false

    private var gaps: [Int] { AnswerKey.gaps(draft.key.filter { !$0.value.isEmpty }, count: draft.count) }

    var body: some View {
        Form {
            Section {
                TextField("标题", text: $draft.title)
                Stepper(value: $draft.count, in: 0...300) {
                    LabeledContent("题目数", value: "\(draft.count)")
                }
            } footer: {
                if draft.key.isEmpty {
                    Text("没有识别出答案。可以逐题填写，或回到上一步换一种答案来源。只填题目数、不填答案时，交卷后不判分。")
                } else if gaps.isEmpty {
                    Text("已识别 \(draft.key.count) 题。请对照原答案核对。")
                } else {
                    Text("已识别 \(draft.key.count) 题，缺 \(gaps.count) 题：\(Self.ranges(gaps))。缺的题标为橙色，可以手动填写。")
                }
            }
            if !draft.answerText.isEmpty {
                Section {
                    DisclosureGroup("答案原文", isExpanded: $showRaw) {
                        Text(draft.answerText).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            Section("答案") {
                ForEach(Array(stride(from: 1, through: max(draft.count, 1), by: 1)), id: \.self) { n in
                    if draft.count > 0 {
                        HStack {
                            Text("\(n)")
                                .font(.body.monospacedDigit())
                                .frame(width: 44, alignment: .leading)
                                .foregroundStyle(draft.key[n]?.isEmpty ?? true ? Color.orange : Color.primary)
                            TextField("未填", text: binding(n))
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                        }
                    }
                }
            }
        }
        .navigationTitle("核对答案")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(saveTitle) { onSave(draft) }
            }
        }
    }

    private func binding(_ n: Int) -> Binding<String> {
        Binding {
            draft.key[n] ?? ""
        } set: { v in
            let letters = v.uppercased().filter { ("A"..."O").contains($0) }
            draft.key[n] = letters.isEmpty ? nil : String(letters)
            if n > draft.count { draft.count = n }
        }
    }

    /// [1,2,3,7,9,10] → "1–3、7、9–10"
    static func ranges(_ ns: [Int]) -> String {
        var parts: [String] = []
        var i = 0
        while i < ns.count {
            var j = i
            while j + 1 < ns.count && ns[j + 1] == ns[j] + 1 { j += 1 }
            parts.append(i == j ? "\(ns[i])" : "\(ns[i])–\(ns[j])")
            i = j + 1
        }
        return parts.joined(separator: "、")
    }
}
