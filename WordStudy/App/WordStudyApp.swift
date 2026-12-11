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
    var body: some View {
        TabView {
            TodayView()
                .tabItem { Label("背单词", systemImage: "rectangle.stack") }
            BooksView()
                .tabItem { Label("词书", systemImage: "books.vertical") }
            LookupView()
                .tabItem { Label("查词", systemImage: "magnifyingglass") }
            MeView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
    }
}
