import AVFoundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ListeningView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \AudioItem.createdAt, order: .reverse) private var items: [AudioItem]
    @State private var showImporter = false
    @State private var importError: String?
    @State private var player = AudioPlayer.shared

    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("尚无音频", systemImage: "headphones")
                    } description: {
                        Text("导入 mp3、m4a、wav 等听力音频后，可以倍速播放、AB 复读、添加书签。")
                    } actions: {
                        Button("导入音频") { showImporter = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
                ForEach(items) { item in
                    NavigationLink {
                        PlayerView(item: item)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).lineLimit(2)
                                Text(subtitle(item)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if player.itemId == item.id && player.isPlaying {
                                Image(systemName: "waveform").foregroundStyle(.tint)
                            }
                        }
                    }
                }
                .onDelete { idx in
                    for i in idx {
                        let item = items[i]
                        if player.itemId == item.id { player.stop() }
                        FileStore.remove(item.fileName)
                        ctx.delete(item)
                    }
                    try? ctx.save()
                }
            }
            .navigationTitle("听力")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入音频")
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { importAudio(urls) }
            }
            .alert("导入失败", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .safeAreaInset(edge: .bottom) {
                if player.itemId != nil, let current = items.first(where: { $0.id == player.itemId }) {
                    MiniPlayerBar(item: current)
                }
            }
            .onAppear(perform: bindSaving)
        }
    }

    private func subtitle(_ item: AudioItem) -> String {
        var parts = [TimeText.format(item.duration)]
        if item.position > 1 { parts.append("听到 \(TimeText.format(item.position))") }
        if item.transcript != nil { parts.append("有原文") }
        return parts.joined(separator: " · ")
    }

    private func importAudio(_ urls: [URL]) {
        Task {
            var failed: [String] = []
            for url in urls {
                do {
                    let name = try FileStore.importFile(from: url)
                    let asset = AVURLAsset(url: FileStore.url(name))
                    let d = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
                    ctx.insert(AudioItem(title: url.deletingPathExtension().lastPathComponent, fileName: name,
                                         duration: d.isFinite ? d : 0))
                } catch {
                    failed.append(url.lastPathComponent)
                }
            }
            try? ctx.save()
            if !failed.isEmpty { importError = "以下文件未能导入：\(failed.joined(separator: "、"))" }
        }
    }

    /// 播放器定时回报位置，写回对应的音频记录。
    private func bindSaving() {
        let context = ctx
        player.onPositionSave = { id, t in
            let d = FetchDescriptor<AudioItem>(predicate: #Predicate { $0.id == id })
            if let item = try? context.fetch(d).first {
                item.position = t
                item.lastPlayedAt = .now
                try? context.save()
            }
        }
    }
}

/// 列表底部的迷你播放条。
struct MiniPlayerBar: View {
    let item: AudioItem
    @State private var player = AudioPlayer.shared

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline).lineLimit(1)
                Text("\(TimeText.format(player.currentTime)) / \(TimeText.format(player.duration))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Button { player.skip(-5) } label: { Image(systemName: "gobackward.5") }
                .accessibilityLabel("后退 5 秒")
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").imageScale(.large)
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct PlayerView: View {
    @Bindable var item: AudioItem
    @Environment(\.modelContext) private var ctx
    @State private var player = AudioPlayer.shared
    @State private var scrubbing: Double?
    @State private var transcribing: Task<Void, Never>?
    @State private var transcribeError: String?
    @State private var lookup: WordRef?
    @State private var newBookmark = ""
    @State private var addingBookmark = false

    private var isCurrent: Bool { player.itemId == item.id }

    /// 0.75 → "0.75x"，1.0 → "1x"，1.5 → "1.5x"
    static func rateText(_ r: Double) -> String {
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s + "x"
    }

    var body: some View {
        List {
            Section {
                controls
            }
            Section {
                Picker("倍速", selection: Binding(get: { player.rate }, set: { r in
                    player.setRate(r)
                    item.rate = r
                })) {
                    ForEach(AudioPlayer.rates, id: \.self) { Text(Self.rateText($0)).tag($0) }
                }
                HStack {
                    Text("AB 复读")
                    Spacer()
                    Text(abText).foregroundStyle(.secondary).font(.subheadline.monospacedDigit())
                    Button(abButtonTitle) { player.cycleAB() }
                        .buttonStyle(.bordered)
                }
            } footer: {
                Text("第一次点设起点 A，第二次设终点 B 并开始在 A、B 之间循环，第三次清除。")
            }

            Section {
                ForEach(item.bookmarks) { b in
                    Button {
                        player.seek(to: b.t)
                        if !player.isPlaying { player.play() }
                    } label: {
                        HStack {
                            Text(TimeText.format(b.t)).font(.body.monospacedDigit())
                            Text(b.label).foregroundStyle(.primary)
                            Spacer()
                        }
                    }
                }
                .onDelete { idx in
                    var list = item.bookmarks
                    list.remove(atOffsets: idx)
                    item.bookmarks = list
                }
                Button("在当前位置添加书签") {
                    newBookmark = ""
                    addingBookmark = true
                }
            } header: {
                Text("书签")
            }

            transcriptSection
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            player.load(id: item.id, url: FileStore.url(item.fileName), title: item.title,
                        startAt: item.position, rate: item.rate)
        }
        .onDisappear { try? ctx.save() }
        .alert("添加书签", isPresented: $addingBookmark) {
            TextField("备注（可留空）", text: $newBookmark)
            Button("取消", role: .cancel) {}
            Button("添加") {
                item.bookmarks = item.bookmarks + [.init(t: player.currentTime, label: newBookmark)]
            }
        }
        .sheet(item: $lookup) { ref in
            NavigationStack { WordLookupPage(word: ref.word) }
                .presentationDetents([.medium, .large])
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let e = player.loadError, isCurrent || player.itemId == nil {
                Text(e).font(.footnote).foregroundStyle(.red)
            }
            Slider(value: Binding(get: { scrubbing ?? (isCurrent ? player.currentTime : item.position) },
                                  set: { scrubbing = $0 }),
                   in: 0...max(1, item.duration)) { editing in
                if !editing, let s = scrubbing {
                    player.seek(to: s)
                    scrubbing = nil
                }
            }
            HStack {
                Text(TimeText.format(scrubbing ?? player.currentTime))
                Spacer()
                Text("-" + TimeText.format(max(0, item.duration - (scrubbing ?? player.currentTime))))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack(spacing: 40) {
                Button { player.skip(-5) } label: { Image(systemName: "gobackward.5").font(.title2) }
                    .accessibilityLabel("后退 5 秒")
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying && isCurrent ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 56))
                }
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                Button { player.skip(5) } label: { Image(systemName: "goforward.5").font(.title2) }
                    .accessibilityLabel("前进 5 秒")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 8)
    }

    private var abText: String {
        switch (player.pointA, player.pointB) {
        case (nil, _): return "未设置"
        case (let a?, nil): return "A \(TimeText.format(a))"
        case (let a?, let b?): return "\(TimeText.format(a)) – \(TimeText.format(b))"
        }
    }

    private var abButtonTitle: String {
        player.pointA == nil ? "设 A" : (player.pointB == nil ? "设 B" : "清除")
    }

    @ViewBuilder
    private var transcriptSection: some View {
        Section {
            if let t = item.transcript {
                Text(WordLink.paragraph(t))
                    .tint(.primary)
                    .lineSpacing(3)
                    .environment(\.openURL, OpenURLAction { url in
                        guard let w = WordLink.word(from: url) else { return .systemAction }
                        lookup = WordRef(word: w)
                        return .handled
                    })
                Button("重新识别", role: .destructive) { transcribe() }
                    .disabled(transcribing != nil)
            } else if transcribing != nil {
                HStack {
                    ProgressView()
                    Text("正在识别").padding(.leading, 8)
                    Spacer()
                    Button("取消") {
                        transcribing?.cancel()
                        transcribing = nil
                    }
                }
            } else {
                Button("识别音频原文") { transcribe() }
            }
            if let transcribeError {
                Text(transcribeError).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("原文")
        } footer: {
            Text(Transcriber.supportsOnDevice
                 ? "使用系统语音识别在本机转写英文，不上传音频。点击原文中的单词可以查看释义。"
                 : "本机不支持离线识别，识别时音频会发送给 Apple 的语音识别服务。")
        }
    }

    private func transcribe() {
        transcribeError = nil
        let url = FileStore.url(item.fileName)
        transcribing = Task {
            do {
                item.transcript = try await Transcriber.transcribe(url)
                try? ctx.save()
            } catch is CancellationError {
            } catch {
                transcribeError = error.localizedDescription
            }
            transcribing = nil
        }
    }
}
