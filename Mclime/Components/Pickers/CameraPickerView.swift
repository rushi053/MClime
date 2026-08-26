import SwiftUI
import UIKit
import AVFoundation

// MARK: - CameraPickerView
//
// SwiftUI wrapper around `UIImagePickerController` configured for the
// camera source. SwiftUI doesn't ship a native camera capture view
// (PhotosPicker only reads from the library) so this UIKit bridge is
// still the cleanest path.
//
// Output: a JPEG of the captured image (compression 0.85) written to
// our temp upload directory. Filename is `Photo-<timestamp>.jpg`.
//
// On iOS Simulator the camera isn't available; the wrapper detects
// that and reports a friendly error so the upload sheet can show a
// meaningful message rather than a black screen.

struct CameraPickerView: UIViewControllerRepresentable {
    var onPick: (PickedFile) -> Void
    var onCancel: () -> Void
    var onError: (Error) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            // Defer the error report to the next runloop tick so
            // SwiftUI's presentation lifecycle finishes installing
            // this view before we surface the error / dismiss.
            DispatchQueue.main.async {
                onError(CameraError.unavailable)
            }
            return UIViewController()
        }

        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPickerView

        init(parent: CameraPickerView) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let image = info[.originalImage] as? UIImage else {
                parent.onError(CameraError.imageMissing)
                return
            }
            guard let data = image.jpegData(compressionQuality: 0.85) else {
                parent.onError(CameraError.encodingFailed)
                return
            }

            let timestamp = ISO8601DateFormatter().string(from: Date())
                .replacingOccurrences(of: ":", with: "-")
            let fileName = "Photo-\(timestamp).jpg"

            do {
                let picked = try PickedFileFactory.writeData(
                    data,
                    fileName: fileName,
                    mimeType: "image/jpeg"
                )
                parent.onPick(picked)
            } catch {
                parent.onError(error)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}

// MARK: - CameraError

enum CameraError: LocalizedError {
    case unavailable
    case imageMissing
    case encodingFailed
    case authorizationDenied

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "The camera isn't available on this device."
        case .imageMissing:
            return "We couldn't read the captured photo."
        case .encodingFailed:
            return "We couldn't encode the photo for upload."
        case .authorizationDenied:
            return "Camera access was denied. Enable it in Settings to capture photos."
        }
    }
}

// MARK: - CameraAuthorization

/// Tiny helper around `AVCaptureDevice.requestAccess` so the upload
/// sheet can ask once and avoid presenting the picker if the user
/// has actively denied access (which would otherwise show a black
/// screen).
enum CameraAuthorization {
    /// Current iOS authorization status. Surfaced so callers (notably
    /// `UploadSheetView`) can decide whether to show an in-app
    /// permission priming sheet *before* triggering the iOS prompt
    /// — the system prompt only fires once per install, so spending
    /// it on a cold tap with no context is the fastest way to earn a
    /// permanent "Don't Allow".
    static var status: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    static func requestIfNeeded() async -> Bool {
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}
