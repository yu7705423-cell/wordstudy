import Foundation
import SwiftData

/// 导入的一篇文章：PDF、图片识别或粘贴的文字。
@Model
final class ReadingDocument {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var openedAt: Date?
    /// 0 PDF，1 图片，2 文本
    var kindRaw: Int
    /// 原文件在 FileStore 里的文件名；粘贴的文字没有。
    var fileName: String?
    /// 整理好的段落，用空行分隔。
    var text: String
    var pageCount: Int
    var ocrPages: Int

    init(title: String, kind: Kind, fileName: String?, paragraphs: [String], pageCount: Int, ocrPages: Int) {
        self.id = UUID()
        self.title = title
        self.createdAt = .now
        self.openedAt = nil
        self.kindRaw = kind.rawValue
        self.fileName = fileName
        self.text = paragraphs.joined(separator: "\n\n")
        self.pageCount = pageCount
        self.ocrPages = ocrPages
    }

    enum Kind: Int {
        case pdf = 0, image = 1, text = 2
        var title: String {
            switch self {
            case .pdf: "PDF"
            case .image: "图片"
            case .text: "文本"
            }
        }
    }

    var kind: Kind { Kind(rawValue: kindRaw) ?? .text }
    var paragraphs: [String] { text.components(separatedBy: "\n\n").filter { !$0.isEmpty } }
}

/// 一次 AI 辅助记忆的结果：逐词小对话 + 串起全部单词的短文。
@Model
final class MemoryRecord {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var wordsRaw: String
    /// 0 英文 + 中文对照，1 中英夹杂
    var modeRaw: Int
    /// MemoryContent 的 JSON
    var contentJSON: String
    var sourceTitle: String
    var presetName: String
    var model: String

    init(words: [String], mode: MemoryMode, content: MemoryContent, sourceTitle: String, presetName: String, model: String) {
        self.id = UUID()
        self.createdAt = .now
        self.wordsRaw = words.joined(separator: "\n")
        self.modeRaw = mode.rawValue
        self.contentJSON = (try? String(data: JSONEncoder().encode(content), encoding: .utf8)) ?? "{}"
        self.sourceTitle = sourceTitle
        self.presetName = presetName
        self.model = model
    }

    var words: [String] { wordsRaw.split(separator: "\n").map(String.init) }
    var mode: MemoryMode { MemoryMode(rawValue: modeRaw) ?? .bilingual }
    var content: MemoryContent? { try? JSONDecoder().decode(MemoryContent.self, from: Data(contentJSON.utf8)) }
}
