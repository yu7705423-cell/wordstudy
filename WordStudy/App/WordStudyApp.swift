import SwiftData
import SwiftUI

@main
struct WordStudyApp: App {
    let container: ModelContainer

    init() {
        Prefs.register()
        // 第一次启动时 Application Support 还不存在，SwiftData 会先报一串错再自己建；提前建好。
        if let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        do {
            container = try ModelContainer(for: Schema(AppSchema.models))
        } catch {
            fatalError("数据库无法打开：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    enum Tab: Hashable { case study, reader, listening, exam, me }
    @State private var tab: Tab = .study
    @State private var openFile: URL?

    var body: some View {
        TabView(selection: $tab) {
            TodayView()
                .tabItem { Label("背单词", systemImage: "rectangle.stack") }
                .tag(Tab.study)
            ReaderListView(openFile: $openFile)
                .tabItem { Label("阅读", systemImage: "doc.text") }
                .tag(Tab.reader)
            ListeningView()
                .tabItem { Label("听力", systemImage: "headphones") }
                .tag(Tab.listening)
            ExamListView()
                .tabItem { Label("刷题", systemImage: "checklist") }
                .tag(Tab.exam)
            MeView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(Tab.me)
        }
        // 在别的 App 里「用其他应用打开」PDF 或文本
        .onOpenURL { url in
            guard url.isFileURL else { return }
            openFile = url
            tab = .reader
        }
    }
}
