// OpenVision - FastCameraService.swift
// Fast camera: every few seconds send a small JPEG of the glasses' current frame to the Nova brain.
// Reuses the frame GlassesManager already receives (no second camera access). Errors are ignored.

import UIKit

enum FastCameraService {
    /// Runs until the surrounding Task is cancelled (backgrounding or switch turned off).
    @MainActor
    static func run(settings: SettingsManager, glasses: GlassesManager) async {
        while !Task.isCancelled {
            let s = settings.settings
            // Only a fresh frame: if the stream is off, skip instead of starting the camera.
            if let api = NovaAPI(settings: s),
               Date().timeIntervalSince(glasses.lastFrameTime) < 2,
               let frame = glasses.lastFrame,
               let jpeg = encode(frame) {
                let body: [String: Any] = [
                    "image_b64": jpeg.base64EncodedString(),
                    "mime": "image/jpeg",
                    "ts": Int(Date().timeIntervalSince1970),
                    "place": ""
                ]
                Task { _ = try? await api.call("POST", "/frames", body: body) }
            }
            let seconds = max(2.0, s.fastCameraInterval)
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    }

    /// Scale to at most 640 px on the long edge, JPEG quality 0.5.
    private static func encode(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let k = min(1, 640 / longest)
        let size = CGSize(width: (image.size.width * k).rounded(), height: (image.size.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return scaled.jpegData(compressionQuality: 0.5)
    }
}
