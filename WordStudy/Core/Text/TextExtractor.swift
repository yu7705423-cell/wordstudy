import Foundation
import PDFKit
import UIKit
import Vision

/// 从 PDF、图片里取文字。全部离线：PDF 文字层用 PDFKit，扫描件用 Vision 识别。
enum TextExtractor {
    struct Result: Sendable {
        var paragraphs: [String]
        var pageCount: Int
        /// 用了 OCR 的页数。
        var ocrPages: Int
    }

    enum Failure: LocalizedError {
        case unreadable
        case empty
        var errorDescription: String? {
            switch self {
            case .unreadable: "文件无法打开，可能已损坏或加了密码。"
            case .empty: "没有识别出文字。"
            }
        }
    }

    /// 一页文字层里的字母少于这个数，就当扫描页处理。
    static let minLettersForTextLayer = 20

    static func pdf(at url: URL, progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> Result {
        guard let doc = PDFDocument(url: url), !doc.isLocked else { throw Failure.unreadable }
        var paragraphs: [String] = []
        var ocr = 0
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            progress?(i, doc.pageCount)
            guard let page = doc.page(at: i) else { continue }
            var text = page.string ?? ""
            if text.filter(\.isLetter).count < minLettersForTextLayer, let image = render(page) {
                text = try await recognize(image)
                ocr += 1
            }
            paragraphs += TextCleaner.paragraphs(text)
        }
        guard !paragraphs.isEmpty else { throw Failure.empty }
        return Result(paragraphs: paragraphs, pageCount: doc.pageCount, ocrPages: ocr)
    }

    static func images(_ images: [CGImage], progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> Result {
        var paragraphs: [String] = []
        for (i, img) in images.enumerated() {
            try Task.checkCancellation()
            progress?(i, images.count)
            paragraphs += TextCleaner.paragraphs(try await recognize(img))
        }
        guard !paragraphs.isEmpty else { throw Failure.empty }
        return Result(paragraphs: paragraphs, pageCount: images.count, ocrPages: images.count)
    }

    /// 把一页 PDF 渲染成图片，长边约 2400 像素。
    static func render(_ page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = 2400 / max(box.width, box.height)
        let size = CGSize(width: box.width * scale, height: box.height * scale)
        return page.thumbnail(of: size, for: .mediaBox).cgImage
    }

    /// 识别一张图里的文字，按从上到下的顺序逐行返回。在后台线程同步执行。
    static func recognize(_ image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US", "zh-Hans"]
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            let obs = request.results ?? []
            // Vision 的坐标原点在左下角：y 大的在上面
            let lines = obs
                .sorted { a, b in
                    abs(a.boundingBox.midY - b.boundingBox.midY) > 0.01
                        ? a.boundingBox.midY > b.boundingBox.midY
                        : a.boundingBox.minX < b.boundingBox.minX
                }
                .compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }
}
