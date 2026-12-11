import AVFoundation
import SwiftUI
import UserNotifications

struct MeView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        NotebookView()
                    } label: {
                        Label("生词本", systemImage: "bookmark")
                    }
                    NavigationLink {
                        ArticleHistoryView()
                    } label: {
                        Label("文章", systemImage: "doc.richtext")
                    }
                    NavigationLink {
                        MemoryHistoryView()
                    } label: {
                        Label("AI 辅助记忆", systemImage: "sparkles")
                    }
                }
                Section("设置") {
                    NavigationLink {
                        AIPresetsView()
                    } label: {
                        Label("AI 接口", systemImage: "network")
                    }
                    NavigationLink {
                        StudySettingsView()
                    } label: {
                        Label("学习", systemImage: "brain")
                    }
                    NavigationLink {
                        SpeechSettingsView()
                    } label: {
                        Label("朗读", systemImage: "speaker.wave.2")
                    }
                    NavigationLink {
                        ReminderSettingsView()
                    } label: {
                        Label("复习提醒", systemImage: "bell")
                    }
                }
                Section {
                    NavigationLink {
                        AcknowledgementsView()
                    } label: {
                        Label("致谢", systemImage: "heart.text.square")
                    }
                    LabeledContent("版本", value: AppInfo.version)
                }
            }
            .navigationTitle("我的")
        }
    }
}

enum AppInfo {
    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "\(v) (\(b))"
    }
}

struct StudySettingsView: View {
    @AppStorage(Prefs.retention) private var retention = 0.9
    @AppStorage(Prefs.reviewLimit) private var reviewLimit = 0
    @AppStorage(Prefs.spellingDefault) private var spelling = false
    @AppStorage(Prefs.autoSpeak) private var autoSpeak = true

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading) {
                    LabeledContent("目标记忆率", value: "\(Int((retention * 100).rounded()))%")
                    Slider(value: $retention, in: 0.8...0.97, step: 0.01)
                }
            } footer: {
                Text("复习时仍能回想起来的概率目标。调高后复习间隔变短、复习次数增加；调低则相反。默认 90%。")
            }
            Section {
                Stepper(value: $reviewLimit, in: 0...5000, step: 50) {
                    LabeledContent("每日复习上限", value: reviewLimit == 0 ? "不限" : "\(reviewLimit) 个")
                }
            } footer: {
                Text("到期单词超过上限时，超出部分顺延到之后。设为「不限」时全部安排。")
            }
            Section {
                Toggle("默认拼写", isOn: $spelling)
                Toggle("自动朗读单词", isOn: $autoSpeak)
            } footer: {
                Text("默认拼写对设为「跟随全局」的词书生效；每本词书可以单独设置，学习时也可以临时切换。")
            }
        }
        .navigationTitle("学习")
    }
}

struct SpeechSettingsView: View {
    @AppStorage(Prefs.accent) private var accent = "en-US"
    @AppStorage(Prefs.speechRate) private var rate = 0.45
    @AppStorage(Prefs.voiceId) private var voiceId = ""

    private var voices: [AVSpeechSynthesisVoice] {
        SpeechService.englishVoices().filter { $0.language == accent }
    }

    var body: some View {
        Form {
            Section {
                Picker("口音", selection: $accent) {
                    Text("美式").tag("en-US")
                    Text("英式").tag("en-GB")
                }
                .pickerStyle(.segmented)
                .onChange(of: accent) { voiceId = "" }
                VStack(alignment: .leading) {
                    LabeledContent("语速", value: String(format: "%.2f", rate))
                    Slider(value: $rate, in: 0.25...0.6, step: 0.01)
                }
                Button("试听") {
                    SpeechService.shared.speak("The quick brown fox jumps over the lazy dog.")
                }
            }
            Section {
                Picker("语音", selection: $voiceId) {
                    Text("自动选择").tag("")
                    ForEach(voices, id: \.identifier) { v in
                        Text(voiceName(v)).tag(v.identifier)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("语音")
            } footer: {
                Text("「增强」「优化」质量的语音更自然，可在系统「设置 - 辅助功能 - 朗读内容 - 声音」中下载。")
            }
        }
        .navigationTitle("朗读")
    }

    private func voiceName(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: "\(v.name)（优化）"
        case .enhanced: "\(v.name)（增强）"
        default: v.name
        }
    }
}

struct ReminderSettingsView: View {
    @AppStorage(Prefs.reminderOn) private var on = false
    @AppStorage(Prefs.reminderMinutes) private var minutes = 20 * 60
    @State private var denied = false

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            minutes = (c.hour ?? 20) * 60 + (c.minute ?? 0)
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("每日提醒", isOn: $on)
                if on {
                    DatePicker("时间", selection: time, displayedComponents: .hourAndMinute)
                }
            } footer: {
                if denied {
                    Text("通知权限未开启，请在系统设置中允许 WordStudy 发送通知。")
                } else {
                    Text("每天在设定的时间发送一条复习提醒。")
                }
            }
        }
        .navigationTitle("复习提醒")
        .onChange(of: on) { update() }
        .onChange(of: minutes) { update() }
    }

    private func update() {
        Task {
            denied = !(await ReminderService.apply(on: on, minutes: minutes))
        }
    }
}

enum ReminderService {
    static let id = "daily-review"

    /// 返回是否成功（关闭提醒总是成功）。
    static func apply(on: Bool, minutes: Int) async -> Bool {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard on else { return true }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { return false }
        let content = UNMutableNotificationContent()
        content.title = "WordStudy"
        content.body = "今日的单词复习已就绪。"
        content.sound = .default
        var dc = DateComponents()
        dc.hour = minutes / 60
        dc.minute = minutes % 60
        let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        return true
    }
}

struct AcknowledgementsView: View {
    struct Item: Identifiable {
        let id: String
        let name: String
        let author: String
        let license: String
        let url: String
        let usage: String
        let file: String
    }

    static let items: [Item] = [
        Item(id: "ecdict", name: "ECDICT", author: "Linwei (skywind3000)", license: "MIT",
             url: "https://github.com/skywind3000/ECDICT", usage: "词典释义、词形变化。已筛选词条并转换为 SQLite。",
             file: "ECDICT"),
        Item(id: "kb", name: "english-vocabulary", author: "KyleBing", license: "BSD-3-Clause",
             url: "https://github.com/KyleBing/english-vocabulary", usage: "词书、音标、词组与例句。已合并去重并转换为 SQLite。",
             file: "english-vocabulary"),
        Item(id: "fsrs", name: "swift-fsrs", author: "Ben Smiley 与 open-spaced-repetition 贡献者", license: "MIT",
             url: "https://github.com/open-spaced-repetition/swift-fsrs", usage: "记忆曲线排期（FSRS 算法）。未改动。",
             file: "swift-fsrs"),
    ]

    var body: some View {
        List {
            Section {
                ForEach(Self.items) { item in
                    NavigationLink {
                        LicenseTextView(item: item)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text("\(item.author) · \(item.license)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("系统语音、PDF 与文字识别均使用 iOS 内置功能。")
            }
        }
        .navigationTitle("致谢")
    }
}

struct LicenseTextView: View {
    let item: AcknowledgementsView.Item

    private var text: String {
        guard let url = Bundle.main.url(forResource: item.file, withExtension: "txt"),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return s
    }

    var body: some View {
        List {
            Section {
                LabeledContent("作者", value: item.author)
                LabeledContent("授权", value: item.license)
                if let u = URL(string: item.url) {
                    Link(item.url, destination: u).font(.footnote)
                }
                Text(item.usage).font(.footnote)
            }
            Section("授权全文") {
                Text(text).font(.caption.monospaced()).textSelection(.enabled)
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
