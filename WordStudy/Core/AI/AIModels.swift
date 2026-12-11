import Foundation
import SwiftData

/// 一套 AI 接口预设。API Key 不在这里，在钥匙串里，键名是 id。
@Model
final class AIPreset {
    @Attribute(.unique) var id: UUID
    var name: String
    var baseURL: String
    var model: String
    var temperature: Double
    /// 最大输出长度，0 表示不传、用接口默认。
    var maxTokens: Int
    var isActive: Bool
    var createdAt: Date

    init(name: String, baseURL: String = "", model: String = "", temperature: Double = 0.7, maxTokens: Int = 0) {
        self.id = UUID()
        self.name = name
        self.baseURL = baseURL
        self.model = model
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.isActive = false
        self.createdAt = .now
    }

    var keychainAccount: String { id.uuidString }

    var apiKey: String {
        get { Keychain.read(keychainAccount) ?? "" }
        set {
            if newValue.isEmpty { Keychain.delete(keychainAccount) } else { Keychain.save(newValue, for: keychainAccount) }
        }
    }

    /// 地址、模型、密钥都填了才算可用。
    var isComplete: Bool {
        !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !model.trimmingCharacters(in: .whitespaces).isEmpty
            && !apiKey.isEmpty
    }

    var config: LLMConfig {
        LLMConfig(baseURL: baseURL, apiKey: apiKey, model: model, temperature: temperature, maxTokens: maxTokens)
    }
}

/// 一篇生成的文章。
@Model
final class ArticleRecord {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    /// 生成那天，yyyy-MM-dd。
    var dayKey: String
    /// 目标单词，用换行分隔。
    var wordsRaw: String
    var title: String
    var titleZh: String
    /// ArticleContent 的 JSON。
    var contentJSON: String
    var presetName: String
    var model: String
    /// 生成时给每个词指定的释义，[单词: "n. 弹簧"] 的 JSON。旧记录没有这一项。
    var sensesJSON: String = "{}"

    init(dayKey: String, words: [String], content: ArticleContent, presetName: String, model: String,
         senses: [String: String] = [:]) {
        self.id = UUID()
        self.createdAt = .now
        self.dayKey = dayKey
        self.wordsRaw = words.joined(separator: "\n")
        self.title = content.title
        self.titleZh = content.titleZh
        self.contentJSON = (try? String(data: JSONEncoder().encode(content), encoding: .utf8)) ?? "{}"
        self.presetName = presetName
        self.model = model
        self.sensesJSON = (try? String(data: JSONEncoder().encode(senses), encoding: .utf8)) ?? "{}"
    }

    var senses: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(sensesJSON.utf8))) ?? [:]
    }

    var words: [String] { wordsRaw.split(separator: "\n").map(String.init) }

    var content: ArticleContent? {
        try? JSONDecoder().decode(ArticleContent.self, from: Data(contentJSON.utf8))
    }

    static func dayKey(_ date: Date = .now) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

enum AIPresetStore {
    /// 当前使用的预设：标为当前的那一套；没有就取第一套填全了的。
    static func active(_ presets: [AIPreset]) -> AIPreset? {
        presets.first(where: { $0.isActive && $0.isComplete }) ?? presets.first(where: \.isComplete)
    }

    static func activate(_ p: AIPreset, in all: [AIPreset]) {
        for x in all { x.isActive = (x.id == p.id) }
    }
}
