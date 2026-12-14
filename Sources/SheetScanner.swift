import SwiftUI
import VisionKit

struct SheetScanner: UIViewControllerRepresentable {
    let finish: (Result<URL, Error>?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let finish: (Result<URL, Error>?) -> Void

        init(_ finish: @escaping (Result<URL, Error>?) -> Void) {
            self.finish = finish
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            finish(nil)
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFailWithError error: Error) {
            finish(.failure(error))
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            guard scan.pageCount > 0 else { finish(nil); return }
            let date = DateFormatter()
            date.dateFormat = "yyyy-MM-dd HH-mm-ss"
            let url = Store.folder.appendingPathComponent("Scan \(date.string(from: Date())).pdf")
            do {
                // Papierformat in Punkten begrenzen, da PianoScan mit 250 dpi rendert.
                let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
                try renderer.writePDF(to: url) { context in
                    for index in 0..<scan.pageCount {
                        autoreleasepool {
                            let image = scan.imageOfPage(at: index)
                            let scale = 842 / max(image.size.width, image.size.height)
                            let page = CGRect(origin: .zero, size: CGSize(
                                width: image.size.width * scale, height: image.size.height * scale))
                            context.beginPage(withBounds: page, pageInfo: [:])
                            image.draw(in: page)
                        }
                    }
                }
                finish(.success(url))
            } catch {
                finish(.failure(error))
            }
        }
    }
}
