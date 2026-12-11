# WordStudy 开发规则

需求见 `docs/需求.md`，架构见 `ARCHITECTURE.md`。本文件只放硬性规则。

1. **只用 iOS 原生组件。** SwiftUI 系统控件，不引入第三方 UI 库。需要 UIKit 的（`PDFView`）用 `UIViewRepresentable` 包一层。
2. **第三方依赖要先过授权。** 目前只有 `swift-fsrs`（MIT）。新加任何库、数据、图标之前先查授权；
   GPL、CC BY-SA、NC、ND、来源说不清的先问用户。用了就同时写进 `THIRD-PARTY-NOTICES.md` 和 App 内「致谢」。
3. **API Key 只进 Keychain。** 不进 SwiftData、不进 UserDefaults、不进备份文件、不打日志。
4. **花钱的请求知情、不自动重试。** 每个调 AI 的操作都是用户点了才发；发之前显示这次要调几次；失败只报错，不自动重发、不换接口重发。
5. **离线功能不碰网络。** 背单词、查词、朗读、PDF 识别、音频都必须离线可用。
6. **`Features` 之间互不 import**，共用的东西放 `Core`。`Core` 不 import SwiftUI（模型除外）。
7. **不手改 `.xcodeproj`。** 工程只由 `project.yml` 生成，`.xcodeproj` 不入库。
8. **界面文案用中文书面语**，陈述句，不用语气词。
9. **用户数据与词典分开。** 学习记录按单词文本关联词典，不按词典行号。
10. **Core 层的逻辑要有单元测试**（SRS 排期、答案表解析、词形还原、AI 结果解析、baseURL 规范化）。
