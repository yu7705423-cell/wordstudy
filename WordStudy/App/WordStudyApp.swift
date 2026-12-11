import SwiftData
import SwiftUI

@main
struct WordStudyApp: App {
    let container: ModelContainer

    init() {
        Prefs.register()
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
