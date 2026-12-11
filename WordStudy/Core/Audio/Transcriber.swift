import Foundation
import Speech

/// 把一段英文音频转成文字。尽量在本机识别，不上传。
enum Transcriber {
    enum Failure: LocalizedError {
        case denied
        case unavailable
        case empty
        var errorDescription: String? {
            switch self {
            case .denied: "语音识别权限未开启，请在系统设置中允许 WordStudy 使用语音识别。"
            case .unavailable: "本机当前无法进行英文语音识别。"
            case .empty: "没有识别出文字。"
            }
        }
    }

    static func authorize() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    /// 本机识别是否可用。不可用时识别会把音频发给 Apple 的服务器，界面上要写明。
    static var supportsOnDevice: Bool {
        SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition ?? false
    }

    static func transcribe(_ url: URL) async throws -> String {
        guard await authorize() else { throw Failure.denied }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            throw Failure.unavailable
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }

        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func claim() -> Bool {
                lock.lock(); defer { lock.unlock() }
                if done { return false }
                done = true
                return true
            }
        }
        let once = Once()
        let holder = TaskHolder()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                holder.task = recognizer.recognitionTask(with: request) { result, error in
                    if let error {
                        if once.claim() { cont.resume(throwing: error) }
                        return
                    }
                    guard let result, result.isFinal else { return }
                    let text = result.bestTranscription.formattedString
                    if once.claim() {
                        text.isEmpty ? cont.resume(throwing: Failure.empty) : cont.resume(returning: text)
                    }
                }
            }
        } onCancel: {
            holder.task?.cancel()
        }
    }

    private final class TaskHolder: @unchecked Sendable {
        var task: SFSpeechRecognitionTask?
    }
}
