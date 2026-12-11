import PDFKit
import SwiftUI
import VisionKit

/// 系统的文档扫描（自动裁边、拉正）。
struct DocumentScannerView: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScannerView
        init(_ p: DocumentScannerView) { parent = p }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onFinish((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }

        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onCancel()
        }
    }
}

/// 原文件：PDF 用 PDFView，图片直接显示。
struct OriginalFileView: View {
    let url: URL
    let isPDF: Bool

    var body: some View {
        if isPDF {
            PDFKitView(url: url)
        } else {
            ImagePagesView(urls: [url])
        }
    }
}

/// 几张图片竖着排，可以双指缩放。
struct ImagePagesView: View {
    let urls: [URL]
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        let images = urls.compactMap { UIImage(contentsOfFile: $0.path) }
        if images.isEmpty {
            ContentUnavailableView("原文件不存在", systemImage: "doc.questionmark")
        } else {
            GeometryReader { geo in
                ScrollView([.vertical, .horizontal]) {
                    VStack(spacing: 8) {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width * scale * pinch)
                        }
                    }
                }
                .gesture(MagnificationGesture()
                    .updating($pinch) { v, s, _ in s = v }
                    .onEnded { v in scale = min(max(scale * v, 1), 4) })
            }
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.document = PDFDocument(url: url)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {}
}
