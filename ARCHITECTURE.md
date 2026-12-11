# WordStudy 架构

需求见 `docs/需求.md`。本文件说「怎么做」。

---

## 1. 技术选型

| 项 | 选择 | 理由 |
|---|---|---|
| 最低系统 | iOS 17.0 | SwiftData、`@Observable`、新版 `ContentUnavailableView` 都从 17 开始；覆盖 iPhone XS 及以后 |
| 语言 | Swift 6（严格并发） | |
| UI | SwiftUI，全部系统组件 | 需求 R-10.1 |
| 数据库（用户数据） | SwiftData | 系统自带，和 SwiftUI 直接绑定 |
| 词典（只读） | SQLite，系统自带 `libsqlite3`，打包进 App | 几十万词条，只读查询，用 SwiftData 不合适 |
| 记忆曲线 | FSRS，`swift-fsrs`（MIT） | 需求 R-2.1 |
| 朗读 | `AVSpeechSynthesizer` | 离线、免费 |
| PDF | `PDFKit` 取文字层，`Vision` OCR 兜底 | 都是系统框架，离线 |
| 音频 | `AVAudioPlayer` / `AVPlayer` + `MPNowPlayingInfoCenter` | 后台播放、锁屏控制 |
| 语音转文字 | `Speech`（`SFSpeechRecognizer`，尽量走设备端） | R-6.6 |
| 网络 | `URLSession` + `AsyncBytes`（SSE 流式） | 不引入第三方网络库 |
| 密钥 | Keychain（`Security` 框架） | R-9.7 |
| 工程 | XcodeGen（`project.yml` 生成 `.xcodeproj`） | `.xcodeproj` 是机器格式，手改容易坏、合并必冲突；`project.yml` 是几十行文本 |
| 打包上传 | GitHub Actions 的 macOS 机器 + `xcodebuild` + App Store Connect API | 你不一定要有 Mac，见第 8 节 |

**第三方依赖只有一个：`swift-fsrs`。** 其余全部用系统框架。

---

## 2. 目录结构

```
wordstudy/
├── project.yml                 XcodeGen 工程描述
├── WordStudy/
│   ├── App/                    入口、TabView、依赖注入
│   ├── Features/               按功能分，每个功能一个文件夹
│   │   ├── Study/              背单词、拼写、学习统计
│   │   ├── Books/              词书列表、自建词书、生词本
│   │   ├── Reader/             PDF / 图片 / 文本导入，阅读视图，点词查义
│   │   ├── Listening/          音频导入与播放器
│   │   ├── Exam/               试卷导入、答题卡、判分、错题本
│   │   ├── AIMemory/           AI 辅助记忆（对话 + 短文）
│   │   └── Settings/           API 预设、朗读、学习计划、备份、致谢
│   ├── Core/                   不依赖界面的逻辑，可单测
│   │   ├── Models/             SwiftData 模型
│   │   ├── Dictionary/         词典查询、词形还原
│   │   ├── SRS/                FSRS 封装、每日队列
│   │   ├── Speech/             TTS 封装
│   │   ├── TextExtraction/     PDF 文字层、OCR、分词
│   │   ├── Exam/               答案表解析、判分
│   │   ├── AI/                 接口客户端、预设、提示词模板、结果解析
│   │   └── Storage/            文件存放、备份打包、Keychain
│   └── Resources/
│       ├── dict.sqlite         词典（构建脚本生成，见第 3 节）
│       └── Localizable.xcstrings
├── WordStudyTests/             单元测试（Core 层为主）
├── scripts/
│   └── build_dict.py           ECDICT CSV → dict.sqlite
├── .github/workflows/
│   ├── ci.yml                  每次推送：编译 + 单测
│   └── testflight.yml          手动触发 / 打 tag：打包上传 TestFlight
├── docs/需求.md
├── THIRD-PARTY-NOTICES.md
└── CLAUDE.md                   开发硬性规则
```

`Features/*` 只能依赖 `Core/*`，`Features` 之间互不依赖；跨功能的跳转（比如「阅读里选的词 → AI 辅助记忆」）通过 App 层的路由传参。

---

## 3. 词典与词书

### 3.1 数据来源

| 来源 | 授权 | 用来做什么 |
|---|---|---|
| **ECDICT**（skywind3000/ECDICT） | MIT | 查词（音标、中英释义、词形变化）+ 词书（按它的考试标签筛） |
| KyleBing/english-vocabulary | BSD-3-Clause（仓库授权） | **待你确认**，见第 10 节第 2 问 |

ECDICT 每个词带标签：`zk` 中考、`gk` 高考、`cet4`、`cet6`、`ky` 考研、`ielts`、`toefl`、`gre`。
内置词书就是「标签 = X 的所有词」，按词频排序。

### 3.2 打包方式

`scripts/build_dict.py` 读 ECDICT 的 CSV，只留「带考试标签」或「词频前 5 万」的词条（约 7–8 万条），
写成 `dict.sqlite`，预计 20–30 MB，随 App 打包，只读。

```sql
CREATE TABLE entry (
  id INTEGER PRIMARY KEY,
  word TEXT NOT NULL COLLATE NOCASE,
  phonetic TEXT, translation TEXT, definition TEXT,
  pos TEXT, collins INTEGER, oxford INTEGER,
  tags TEXT, bnc INTEGER, frq INTEGER, exchange TEXT
);
CREATE UNIQUE INDEX entry_word ON entry(word);
CREATE TABLE inflection (form TEXT PRIMARY KEY COLLATE NOCASE, lemma TEXT NOT NULL);  -- studied → study
CREATE TABLE book (id TEXT PRIMARY KEY, name TEXT, tag TEXT);
CREATE TABLE book_word (book_id TEXT, entry_id INTEGER, ord INTEGER, PRIMARY KEY(book_id, entry_id));
```

`inflection` 由 ECDICT 的 `exchange` 字段反推，点词查义时先查原词、查不到再还原成原形。

### 3.3 用户数据与词典分开

词典只读，随版本整体替换。用户的学习状态存在 SwiftData，只用**单词文本**关联词典（不用词典的行号），
词典升级不会把学习记录对错位。

---

## 4. 数据模型（SwiftData）

```
StudyBook          正在学的词书：builtinId 或自建；每日新词数、是否拼写、排序方式
  └─ 自建词书的词：CustomBookWord(word, 来源文档)

Card               一个词的记忆状态（全局唯一，按 word）
  word, due, stability, difficulty, reps, lapses, state(new/learning/review/relearning), lastReview
  inNotebook: Bool                 是否在生词本
ReviewLog          每次复习：card, rating, 复习时间, 当时的 stability 等（R-2.3）

Document           导入的 PDF / 图片 / 文本：标题、原文件路径、识别出的正文、识别方式
AudioItem          导入的音频：标题、文件路径、时长、AB 点、书签、所属试卷
ExamPaper          试卷：原文件、答案文件、题目、关联音频
  └─ Question      题号、分部（听力/阅读…）、题型、选项、正确答案、（AI 拆出的）题干
ExamAttempt        一次作答：每题的作答、得分、用时
WrongItem          错题本

AIPreset           API 预设：名字、baseURL、模型、温度、maxTokens、keychainKey（密钥本体在 Keychain）
AIGeneration       一次 AI 辅助记忆的结果：单词列表、模式、每词对话、短文、使用的预设、时间
```

导入的文件本体放在 App 的 `Application Support/Files/<uuid>.<ext>`，数据库里只存相对路径。

---

## 5. 各模块要点

### 5.1 背单词（Study）

- **每日队列**：到期复习（`due <= 现在`，按 due 升序，上限可填）+ 新词（按词书顺序取当日新词数）。新词和复习穿插。
- **卡片流程**：显示单词（自动朗读）→ 用户回想 → 点「显示答案」→ 四档自评 → FSRS 算下次时间。
- **拼写模式**：显示中文释义 + 可点发音 → `TextField` 输入 → 判定；错了显示逐字母差异，记「忘记」，答案页之后再给一次拼写。
- **撤销**：上一张评错了可以撤销（保留最近一步的 ReviewLog 快照）。

### 5.2 记忆曲线（SRS）

`Core/SRS/Scheduler.swift` 包一层 `swift-fsrs`，界面只调 `scheduler.review(card, rating, now)`。
参数：目标记忆率（默认 0.9）、最大间隔（默认 36500 天）、FSRS 默认权重。将来「用我的记录优化参数」只替换权重。

### 5.3 朗读（Speech）

`SpeechService`：单例，持有一个 `AVSpeechSynthesizer`；`speak(text, accent, rate)`，新请求打断旧请求。
整段朗读时用 `willSpeakRangeOfSpeechString` 回调高亮当前句。
设置里列出系统已装的英文语音（含「增强质量」语音），可以去系统设置下载更好的语音。

### 5.4 PDF 识别与点词查义（Reader）

1. `fileImporter` 选 PDF → 复制进 App 目录。
2. `PDFKit` 逐页取 `page.string`；某页取到的字太少（< 20 个字母）就把该页渲染成图片，用 `VNRecognizeTextRequest`（`.accurate`，语言 `en-US`、`zh-Hans`）识别。
3. 清洗：合并断行、修复行尾连字符（`exam-\nple` → `example`）、去页眉页码。
4. **分词**：`NLTokenizer(unit: .word)` 得到每个单词的范围。
5. **阅读视图**：SwiftUI `Text` 由 `AttributedString` 拼成，每个单词挂一个 `link`（`wordstudy://word/<词>?i=<序号>`），用 `.environment(\.openURL)` 截获点击 → 弹 `.sheet`（`.presentationDetents([.medium, .large])`）显示释义卡。
   系统 `Text` 原生支持换行、动态字体、深色模式，不用自己排版。
6. **选词模式**：工具栏切换后，点词是「选中 / 取消」而不是查义，选中的词高亮；底部出现「AI 辅助记忆（N 个词）」按钮。
7. 原 PDF 视图：`PDFView`（UIViewRepresentable 包一层），可切换。

### 5.5 听力（Listening）

- `AVAudioPlayer`：`rate` 0.5–2.0（`enableRate = true`），AB 复读用定时检查当前时间回跳。
- `AVAudioSession` 设 `.playback`，`Info.plist` 开后台音频；`MPRemoteCommandCenter` 接锁屏按钮。
- 播放器做成一个可复用的视图，在「听力」页和「试卷答题页底部」都能用。

### 5.6 试卷（Exam）

**导入**：选试卷文件 →（可选）选答案文件 → 走 5.4 同一套文字识别。

**答案表解析**（`Core/Exam/AnswerKeyParser`，不花钱）：正则匹配 `1. A`、`1-5 ABCDA`、`1．B`、`(1) C` 等常见写法，
得到 `[题号: 答案]`；确认页列出来，认不出或可疑的标黄，手动改。

**两种做题方式**：

| | 答题卡模式（默认） | 结构化模式（AI 拆题后） |
|---|---|---|
| 怎么来 | 导入完就能用 | 点「用 AI 拆题」，一次请求，确认页核对后入库 |
| 界面 | 上半屏原卷（可缩放），下半屏答题卡：题号 + A/B/C/D 按钮 | 一题一页：题干、选项、文中生词可点 |
| 依赖 | 只需要答案表 | 需要 API |

交卷 → 判分 → 显示对错，错题进错题本。单题「AI 解析」点了才调。

### 5.7 AI 接口（Core/AI）

```swift
protocol LLMClient {
  func complete(_ req: ChatRequest) async throws -> String
  func stream(_ req: ChatRequest) -> AsyncThrowingStream<String, Error>
  func listModels() async throws -> [String]
}
```

- 第一版实现 `OpenAICompatibleClient`：`POST {baseURL}/chat/completions`，`Authorization: Bearer <key>`，`stream: true` 走 SSE。
- `baseURL` 容错：用户填到 `/v1` 还是不填 `/v1`、末尾带不带 `/`，都规范化。
- 错误分类显示：401 密钥错、404 地址或模型错、429 限流、超时、余额不足等，原文附在下面。
- **不自动重试**（R-9.9）。
- 预设存 SwiftData，密钥存 Keychain（键名 = 预设 id）。

### 5.8 AI 辅助记忆（AIMemory）

**默认一次请求**拿到全部结果（R-8.9），要求模型返回 JSON：

```json
{
  "dialogues": [
    { "word": "tired", "lines": [
      { "speaker": "A", "text": "...", "zh": "..." },
      { "speaker": "B", "text": "...", "zh": "..." } ] }
  ],
  "story": { "title": "...", "paragraphs": [ { "text": "...", "zh": "..." } ] }
}
```

- 模式 A（英文 + 中文对照）：`text` 是英文，`zh` 是翻译，界面每句下方小字显示 `zh`。
- 模式 B（中英夹杂）：`text` 是中文夹目标英文词，`zh` 留空。
- 目标词由客户端按单词列表匹配加粗（不依赖模型加标记），点击照样查义。
- 单词很多时（默认超过 15 个）提示「拆成几批，每批一次请求」，用户确认次数后再发。
- 提示词模板存在代码的默认值里，设置中可以查看与改写，改坏了可以恢复默认。
- 模型返回的 JSON 解析失败时：显示原文，不自动重发。

---

## 6. 界面结构

```
TabView
├── 背单词     今日任务卡（新词 N / 复习 M / 开始）→ 学习页；词书切换；统计
├── 阅读       导入的文章列表（+ 导入 PDF / 图片 / 粘贴文本）→ 阅读视图
├── 听力       音频列表（+ 导入）→ 播放器
├── 刷题       试卷列表（+ 导入试卷）→ 答题页；错题本
└── 我的       生词本、AI 生成记录、API 预设、朗读设置、学习计划、备份、致谢
```

AI 辅助记忆不单独占一个 Tab：从阅读选词、生词本、今日学习结束页进入。

---

## 7. 隐私与权限（Info.plist）

| 权限 | 什么时候要 |
|---|---|
| `NSSpeechRecognitionUsageDescription` | 听写音频原文时 |
| `NSCameraUsageDescription` | 拍照导入文章 / 试卷 |
| `NSPhotoLibraryUsageDescription` | 从相册导入（用 `PhotosPicker` 时其实不需要，备用） |
| 后台模式 `audio` | 听力后台播放 |

App 不收集任何数据，App Store 隐私问卷全部填「不收集」。AI 请求直接从手机发到用户自己填的接口。

---

## 8. 上 TestFlight

### 8.1 你需要准备的（只有你能做）

1. **Apple Developer Program 会员**（每年 99 美元 / 688 元），用 Apple ID 在 developer.apple.com 加入。
2. 在 App Store Connect 新建 App：选一个 Bundle ID（建议 `com.<你的名字>.wordstudy`）。
3. App Store Connect → 用户和访问 → 集成 → **App Store Connect API 密钥**：新建一个「App 管理」权限的密钥，下载 `.p8`，记下 Key ID 和 Issuer ID。
4. 把这三样放进 GitHub 仓库的 Secrets（Settings → Secrets and variables → Actions）：
   `ASC_KEY_ID`、`ASC_ISSUER_ID`、`ASC_KEY_P8`（`.p8` 文件全文），再加 `TEAM_ID`（开发者账号的 Team ID）。

### 8.2 流程

- 没有 Mac 也行：`.github/workflows/testflight.yml` 跑在 GitHub 的 macOS 机器上：
  `xcodegen` 生成工程 → `xcodebuild archive`（用 API 密钥自动签名 `-allowProvisioningUpdates`）→ `xcodebuild -exportArchive` → 上传。
  私有仓库每月有免费的 Actions 额度，macOS 机器按 10 倍计时，一次打包大约 10–15 分钟，够用但不宽裕。
- 有 Mac 的话也可以本地 `xcodegen && open WordStudy.xcodeproj`，Xcode 里 Product → Archive 上传。
- 构建号用 Actions 的运行序号，自动递增。
- 上传后在 App Store Connect 的 TestFlight 页把自己加进「内部测试」，手机装 TestFlight App 就能装。
  第一次还要填一下出口合规（App 只用 HTTPS，选「不使用非豁免加密」，并在 Info.plist 写 `ITSAppUsesNonExemptEncryption = NO`）。

---

## 9. 开发顺序

| 阶段 | 内容 | 完成标志 |
|---|---|---|
| **M0** | 工程骨架、`project.yml`、CI 编译、TestFlight 流水线、词典打包脚本 | 一个空壳 App 出现在你手机的 TestFlight 里 |
| **M1** | 词书、背单词、FSRS、朗读、拼写、统计、复习提醒 | 能每天正常背单词 |
| **M2** | 导入 PDF / 图片 / 文本、OCR、阅读视图、点词查义、生词本、自建词书 | 导一篇文章能点词、收词 |
| **M3** | API 预设、测试连接、AI 辅助记忆两种模式 | 阅读里选词 → 生成对话和短文 |
| **M4** | 音频导入、播放器、AB 复读、后台播放、听写原文 | |
| **M5** | 试卷导入、答案表解析、答题卡、判分、错题本、AI 拆题、AI 解析 | 一套卷子从导入做到判分 |
| **M6** | 备份导出 / 恢复、致谢页、细节打磨 | |

每个阶段结束推一次 TestFlight。

---

## 10. 待你确认的问题

1. **Apple 开发者账号**：你已经有了吗？有没有 Mac？没有 Mac 就走 GitHub Actions 打包（第 8 节），需要你把四个 Secrets 填进仓库。
2. **例句来源**：ECDICT 只有释义、没有例句。KyleBing/english-vocabulary 有例句和词组，仓库是 BSD 授权，
   但它在 README 里写明是从 kajweb/dict 简化来的，而 kajweb/dict 的内容是从某商业背单词 App 的词书里抓下来的，
   **原始内容的版权归属说不清**。自己用、只发 TestFlight 风险很低；以后要上架 App Store 就有风险。
   我的建议：第一版只用 ECDICT（干净的 MIT），例句交给 AI 生成（R-8.7）。你要内置例句的话我再接上。
3. **试卷格式**：你手上的试卷主要是什么？（四六级 / 考研 / 雅思托福 / 学校的卷子；PDF 是文字版还是扫描版；答案是单独一份还是在末尾）。决定答案表解析要认哪些写法。
4. **Bundle ID 和 App 名字**：暂定 App 名「WordStudy」、Bundle ID `com.wordstudy.app`，你在 App Store Connect 建好后告诉我真实的。
