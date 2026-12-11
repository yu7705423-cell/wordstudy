import SwiftData
import SwiftUI

/// AI 接口预设列表。
struct AIPresetsView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \AIPreset.createdAt) private var presets: [AIPreset]

    var body: some View {
        List {
            if presets.isEmpty {
                ContentUnavailableView {
                    Label("尚未添加接口", systemImage: "network")
                } description: {
                    Text("支持 OpenAI 兼容格式的接口，例如 DeepSeek、通义千问、Kimi、OpenRouter 与自建中转。")
                } actions: {
                    Button("添加接口") { add() }
                }
            }
            Section {
                ForEach(presets) { p in
                    NavigationLink {
                        AIPresetEditView(preset: p)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name)
                                Text(p.model.isEmpty ? "未填写模型" : p.model)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if AIPresetStore.active(presets)?.id == p.id {
                                Text("当前使用").font(.caption).foregroundStyle(.tint)
                            } else if !p.isComplete {
                                Text("未填完").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button("设为当前") { AIPresetStore.activate(p, in: presets) }
                            .tint(.accentColor)
                    }
                }
                .onDelete { idx in
                    for i in idx {
                        presets[i].apiKey = ""
                        ctx.delete(presets[i])
                    }
                    try? ctx.save()
                }
            } footer: {
                if !presets.isEmpty {
                    Text("API Key 只保存在本机钥匙串中。左滑设为当前使用的接口。")
                }
            }
        }
        .navigationTitle("AI 接口")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    add()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加接口")
            }
        }
    }

    private func add() {
        let p = AIPreset(name: "接口 \(presets.count + 1)")
        if presets.isEmpty { p.isActive = true }
        ctx.insert(p)
        try? ctx.save()
    }
}

extension AIPresetStore {
    static func activate(_ p: AIPreset, in all: [AIPreset]) {
        for x in all { x.isActive = (x.id == p.id) }
    }
}

struct AIPresetEditView: View {
    @Bindable var preset: AIPreset
    @Environment(\.modelContext) private var ctx
    @Query private var all: [AIPreset]

    @State private var key = ""
    @State private var models: [String] = []
    @State private var busy = false
    @State private var result: String?
    @State private var resultOK = false
    @State private var maxTokensText = ""

    var body: some View {
        Form {
            Section("名称") {
                TextField("名称", text: $preset.name)
            }
            Section {
                TextField("https://api.example.com/v1", text: $preset.baseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: key) { _, v in preset.apiKey = v }
            } header: {
                Text("接口")
            } footer: {
                Text("填写到 /v1 为止，例如 https://api.deepseek.com/v1；只填域名时自动补 /v1。")
            }
            Section {
                TextField("模型名", text: $preset.model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("从接口获取模型列表") { fetchModels() }
                    .disabled(busy || preset.baseURL.isEmpty || key.isEmpty)
                if !models.isEmpty {
                    Picker("选择模型", selection: $preset.model) {
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                        if !models.contains(preset.model) {
                            Text(preset.model.isEmpty ? "未选择" : preset.model).tag(preset.model)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
            } header: {
                Text("模型")
            }
            Section {
                VStack(alignment: .leading) {
                    LabeledContent("温度", value: String(format: "%.2f", preset.temperature))
                    Slider(value: $preset.temperature, in: 0...2, step: 0.05)
                }
                TextField("最大输出长度（留空用接口默认）", text: $maxTokensText)
                    .keyboardType(.numberPad)
                    .onChange(of: maxTokensText) { _, v in preset.maxTokens = Int(v.filter(\.isNumber)) ?? 0 }
            } header: {
                Text("参数")
            } footer: {
                Text("温度越高，生成的内容越多样；越低越稳定。")
            }
            Section {
                Button("测试连接") { test() }
                    .disabled(busy || !preset.isComplete)
                if busy { ProgressView() }
                if let result {
                    Text(result)
                        .font(.footnote)
                        .foregroundStyle(resultOK ? Color.green : Color.red)
                        .textSelection(.enabled)
                }
            } footer: {
                Text("测试会发送一次很短的请求，按接口计费。")
            }
            Section {
                Button("设为当前使用") {
                    AIPresetStore.activate(preset, in: all)
                    try? ctx.save()
                }
                .disabled(preset.isActive)
                Button("复制为新预设") { duplicate() }
            }
        }
        .navigationTitle(preset.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            key = preset.apiKey
            maxTokensText = preset.maxTokens > 0 ? "\(preset.maxTokens)" : ""
        }
        .onDisappear { try? ctx.save() }
    }

    private func fetchModels() {
        busy = true
        result = nil
        let config = preset.config
        Task {
            do {
                models = try await LLMClient.listModels(config: LLMConfig(
                    baseURL: config.baseURL, apiKey: key, model: config.model,
                    temperature: config.temperature, maxTokens: config.maxTokens))
                if models.isEmpty {
                    result = "接口没有返回模型列表，请手动填写模型名。"
                    resultOK = false
                }
            } catch {
                result = error.localizedDescription
                resultOK = false
            }
            busy = false
        }
    }

    private func test() {
        busy = true
        result = nil
        let config = preset.config
        Task {
            do {
                let reply = try await LLMClient.chat([.user("Reply with the single word OK.")], config: config, timeout: 60)
                result = "连接成功。模型回复：\(reply)"
                resultOK = true
            } catch {
                result = error.localizedDescription
                resultOK = false
            }
            busy = false
        }
    }

    private func duplicate() {
        let p = AIPreset(name: preset.name + " 副本", baseURL: preset.baseURL, model: preset.model,
                         temperature: preset.temperature, maxTokens: preset.maxTokens)
        ctx.insert(p)
        p.apiKey = key
        try? ctx.save()
    }
}
