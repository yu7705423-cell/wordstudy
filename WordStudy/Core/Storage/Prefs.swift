import Foundation

/// 全局设置的键与默认值。界面里一律用 @AppStorage(Prefs.xxx) 读写，默认值只写在这里。
enum Prefs {
    static let retention = "srs.retention"            // 目标记忆率
    static let reviewLimit = "srs.reviewLimit"        // 每日复习上限，0 表示不限
    static let spellingDefault = "study.spelling"     // 全局默认是否拼写
    static let autoSpeak = "speech.auto"              // 翻到卡片时自动朗读
    static let accent = "speech.accent"               // "en-US" / "en-GB"
    static let speechRate = "speech.rate"             // 0.3 ... 0.6
    static let voiceId = "speech.voice"               // 指定的系统语音，空为自动
    static let reminderOn = "reminder.on"
    static let reminderMinutes = "reminder.minutes"   // 一天中的第几分钟
    static let studyMode = "study.mode"               // 0 常规，1 文章
    static let articleScope = "article.scope"         // 0 只用新词，1 新词与复习词
    static let articleBatch = "article.batch"         // 每篇文章最多放几个单词
    static let articleShowZh = "article.showZh"       // 文章里显示中文翻译
    static let articleUncommon = "article.uncommon"   // 文章里随机用不常见的释义
    static let memoryMode = "memory.mode"             // AI 辅助记忆：0 英文 + 中文对照，1 中英夹杂
    static let memoryLines = "memory.lines"           // 每段对话几句
    static let memoryBatch = "memory.batch"           // 每次请求最多几个单词
    static let memoryUncommon = "memory.uncommon"     // AI 辅助记忆是否随机用不常见释义

    static let defaults: [String: Any] = [
        retention: 0.9,
        reviewLimit: 0,
        spellingDefault: false,
        autoSpeak: true,
        accent: "en-US",
        speechRate: 0.45,
        voiceId: "",
        reminderOn: false,
        reminderMinutes: 20 * 60,
        studyMode: 0,
        articleScope: 0,
        articleBatch: 20,
        articleShowZh: true,
        articleUncommon: true,
        memoryMode: 0,
        memoryLines: 4,
        memoryBatch: 15,
        memoryUncommon: false,
    ]

    static func register() {
        UserDefaults.standard.register(defaults: defaults)
    }

    static var current: UserDefaults { .standard }
}
