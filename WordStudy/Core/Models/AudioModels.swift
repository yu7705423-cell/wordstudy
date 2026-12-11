import Foundation
import SwiftData

/// 导入的一段听力音频。
@Model
final class AudioItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var fileName: String
    var duration: Double
    var createdAt: Date
    var lastPlayedAt: Date?
    /// 上次听到的位置（秒），下次打开从这里继续。
    var position: Double
    var rate: Double
    /// 书签：[{"t": 秒, "label": "..."}] 的 JSON。
    var bookmarksJSON: String
    /// 听写出来的原文，没有为 nil。
    var transcript: String?

    init(title: String, fileName: String, duration: Double) {
        self.id = UUID()
        self.title = title
        self.fileName = fileName
        self.duration = duration
        self.createdAt = .now
        self.lastPlayedAt = nil
        self.position = 0
        self.rate = 1
        self.bookmarksJSON = "[]"
        self.transcript = nil
    }

    struct Bookmark: Codable, Hashable, Identifiable {
        var t: Double
        var label: String
        var id: Double { t }
    }

    var bookmarks: [Bookmark] {
        get { (try? JSONDecoder().decode([Bookmark].self, from: Data(bookmarksJSON.utf8))) ?? [] }
        set {
            let sorted = newValue.sorted { $0.t < $1.t }
            bookmarksJSON = (try? String(data: JSONEncoder().encode(sorted), encoding: .utf8)) ?? "[]"
        }
    }
}

enum TimeText {
    /// 83.4 → "1:23"，3725 → "1:02:05"
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds.rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}
