import UIKit

/// The system camera, for one photo; hands back its JPEG data, or nil when cancelled. Presented full screen, it keeps
/// itself alive until the picker closes.
@MainActor
final class CameraPicker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let done: (Data?) -> Void
    /// The picker on screen; there is one camera.
    private static var current: CameraPicker?

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    private init(done: @escaping (Data?) -> Void) {
        self.done = done
    }

    static func present(from controller: UIViewController, done: @escaping (Data?) -> Void) {
        guard isAvailable else { return done(nil) }
        let coordinator = CameraPicker(done: done)
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = coordinator
        picker.modalPresentationStyle = .fullScreen
        current = coordinator
        controller.topPresented.present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        finish(picker, (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(picker, nil) }

    private func finish(_ picker: UIImagePickerController, _ data: Data?) {
        picker.dismiss(animated: true)
        done(data)
        Self.current = nil
    }
}
