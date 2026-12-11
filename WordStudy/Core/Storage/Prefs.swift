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
    ]

    static func register() {
        UserDefaults.standard.register(defaults: defaults)
    }

    static var current: UserDefaults { .standard }
}
