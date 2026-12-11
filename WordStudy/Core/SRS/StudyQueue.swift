import Foundation

/// 排一次学习的顺序。纯逻辑，可单测。
enum StudyQueue {
    /// 把复习词和新词穿插：按比例均匀地把新词插进复习词之间。
    static func interleave(reviews: [String], news: [String]) -> [String] {
        if news.isEmpty { return reviews }
        if reviews.isEmpty { return news }
        var out: [String] = []
        out.reserveCapacity(reviews.count + news.count)
        let step = Double(reviews.count + news.count) / Double(news.count)
        var nextNew = step / 2
        var r = 0, n = 0
        for i in 0..<(reviews.count + news.count) {
            if n < news.count && (Double(i) >= nextNew - 0.5 || r >= reviews.count) {
                out.append(news[n]); n += 1; nextNew += step
            } else if r < reviews.count {
                out.append(reviews[r]); r += 1
            } else {
                out.append(news[n]); n += 1
            }
        }
        return out
    }

    /// 把每本词书今天还要出的新词数按顺序取齐，跳过已经有卡片的词。
    /// - books: (词书 id, 今日还要几个, 该书按顺序的全部词)
    /// - known: 已经开始学或已经有卡片的词（小写）
    static func pickNew(books: [(id: String, remaining: Int, words: [String])], known: Set<String>) -> [(word: String, bookId: String)] {
        var taken = known
        var out: [(word: String, bookId: String)] = []
        for b in books where b.remaining > 0 {
            var got = 0
            for w in b.words {
                let k = w.lowercased()
                if taken.contains(k) { continue }
                taken.insert(k)
                out.append((word: w, bookId: b.id))
                got += 1
                if got >= b.remaining { break }
            }
        }
        return out
    }

    /// 本次学习里，评分后卡片很快又到期（学习步骤里的 1 分钟、10 分钟），就在本次末尾再出一次。
    static let requeueWithin: TimeInterval = 60 * 60
}

/// 学习统计用到的纯计算。
enum StudyStats {
    /// 连续学习天数：从今天（今天没学就从昨天）往前数，每天都有复习记录。
    static func streak(days: Set<Date>, today: Date, calendar: Calendar = .current) -> Int {
        let t = calendar.startOfDay(for: today)
        var cursor = days.contains(t) ? t : calendar.date(byAdding: .day, value: -1, to: t)!
        var n = 0
        while days.contains(cursor) {
            n += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor)!
        }
        return n
    }
}
