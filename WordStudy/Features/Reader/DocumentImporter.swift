import Foundation
import Observation
import SwiftData
import UIKit

/// 导入文章：复制文件、取文字、存库。界面只看 state。
@MainActor
@Observable
final class DocumentImporter {
    enum State: Equatable {
        case idle
        case working(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    private var task: Task<Void, Never>?

    var isWorking: Bool { if case .working = state { true } else { false } }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
    }

    func dismissError() { state = .idle }

    /// 导入一个 PDF。成功后调用 done 传回新文档。
    func importPDF(_ url: URL, into ctx: ModelContext, done: @escaping (ReadingDocument) -> Void) {
        let title = url.deletingPathExtension().lastPathComponent
        state = .working("正在读取 PDF")
        task = Task {
            do {
                let name = try FileStore.importFile(from: url)
                let fileURL = FileStore.url(name)
                let result = try await Task.detached(priority: .userInitiated) {
                    try await TextExtractor.pdf(at: fileURL) { i, n in
                        Task { @MainActor in self.state = .working("正在识别第 \(i + 1) / \(n) 页") }
                    }
                }.value
                let doc = ReadingDocument(title: title, kind: .pdf, fileName: name, paragraphs: result.paragraphs,
                                          pageCount: result.pageCount, ocrPages: result.ocrPages)
                ctx.insert(doc)
                try? ctx.save()
                state = .idle
                done(doc)
            } catch is CancellationError {
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func importImages(_ images: [UIImage], title: String, into ctx: ModelContext, done: @escaping (ReadingDocument) -> Void) {
        guard !images.isEmpty else { return }
        state = .working("正在识别图片")
        let cgs = images.compactMap { Self.upright($0) }
        task = Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try await TextExtractor.images(cgs) { i, n in
                        Task { @MainActor in self.state = .working("正在识别第 \(i + 1) / \(n) 张") }
                    }
                }.value
                // 第一张图存下来，阅读页可以对照原图
                let name = images.first?.jpegData(compressionQuality: 0.8).flatMap { try? FileStore.save($0, ext: "jpg") }
                let doc = ReadingDocument(title: title, kind: .image, fileName: name, paragraphs: result.paragraphs,
                                          pageCount: result.pageCount, ocrPages: result.ocrPages)
                ctx.insert(doc)
                try? ctx.save()
                state = .idle
                done(doc)
            } catch is CancellationError {
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func importText(_ text: String, title: String, into ctx: ModelContext) -> ReadingDocument? {
        let paragraphs = TextCleaner.paragraphs(text)
        guard !paragraphs.isEmpty else { return nil }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let doc = ReadingDocument(title: t.isEmpty ? Self.defaultTitle(paragraphs[0]) : t, kind: .text,
                                  fileName: nil, paragraphs: paragraphs, pageCount: 1, ocrPages: 0)
        ctx.insert(doc)
        try? ctx.save()
        return doc
    }

    /// 没有标题时取第一段开头。有意截断：标题只显示一行。
    static func defaultTitle(_ first: String) -> String {
        first.count > 30 ? String(first.prefix(30)) + "…" : first
    }

    /// 相机拍的照片带方向信息，cgImage 本身是横的；重画一遍让文字朝上，OCR 才认得出。
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let size = image.size
        let longest = max(size.width, size.height)
        let scale = longest > 3000 ? 3000 / longest : 1
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }.cgImage
    }
}
