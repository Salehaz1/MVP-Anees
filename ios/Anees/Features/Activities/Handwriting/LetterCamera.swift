import SwiftUI

#if os(iOS)
import UIKit
#endif

/// Captures a photo of a handwritten letter.
///
/// **Always encodes JPEG.** iOS captures HEIC by default and the backend
/// decodes with OpenCV, which cannot read it — the upload would fail at the
/// server with a format error the child cannot act on. Encoding here means the
/// contract is satisfied before anything leaves the device.
///
/// The image is held in memory and released after upload. Handwriting
/// photographs are not stored: a child photographing homework may capture more
/// than homework, and the backend keeps only the score.
@MainActor
final class LetterCameraModel: ObservableObject {
    @Published var captured: Data?
    @Published private(set) var isDenied = false

    /// Long edge of the uploaded image.
    ///
    /// The model consumes a 32×32 canvas, so a 12-megapixel photo is entirely
    /// wasted bandwidth on a phone connection. Large enough that the
    /// evaluator's preprocessing still has detail to work with.
    static let maximumDimension: CGFloat = 1280

    /// Below the backend's 8 MB ceiling with room to spare after downscaling.
    static let jpegQuality: CGFloat = 0.8

    #if os(iOS)
    /// Downscales and encodes as JPEG.
    func accept(_ image: UIImage) {
        captured = Self.encode(image)
    }

    static func encode(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, maximumDimension / max(longest, 1))

        let target = CGSize(
            width: image.size.width * scale,
            height: image.size.height * scale
        )

        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: jpegQuality)
    }
    #endif

    func clear() {
        captured = nil
    }

    func markDenied() {
        isDenied = true
    }
}

/// Where a photo comes from.
///
/// Declared outside the `#if os(iOS)` block below because `HandwritingView`
/// holds one in `@State`, and `scripts/typecheck-ios.sh` compiles that view
/// against the macOS SDK where `LetterCamera` itself does not exist.
enum LetterImageSource: String, Identifiable {
    case camera
    case library

    var id: String { rawValue }
}

#if os(iOS)
/// Thin wrapper over `UIImagePickerController`.
///
/// Used rather than `PhotosPicker` because it serves both sources from one
/// type and hands back a `UIImage`, which is what the JPEG encoding above
/// needs. The camera is the usual route — the child writes on paper and
/// photographs it — but the writing is often already on the roll, and the
/// Simulator has no camera at all.
struct LetterCamera: UIViewControllerRepresentable {
    let source: LetterImageSource
    let onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        // Falls back to the library when no camera exists — the simulator has
        // none, and a screen that cannot be opened there cannot be tested.
        picker.sourceType =
            (source == .camera && UIImagePickerController.isSourceTypeAvailable(.camera))
            ? .camera : .photoLibrary
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onFinish: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCapture: (UIImage) -> Void
        private let onFinish: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onFinish: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onFinish = onFinish
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            onFinish()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish()
        }
    }
}
#endif
