#if !APPSTORE
import AVFoundation

/// Runs the front camera only for the length of a scan and hands over each analysed face.
final class FaceCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "nook.faceid.camera")
    private var onFace: ((FaceEngine.Face) -> Void)?
    private var configured = false

    func start(_ onFace: @escaping (FaceEngine.Face) -> Void) {
        queue.async { [self] in
            self.onFace = onFace
            if !configured {
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified),
                      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
                session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                guard session.canAddOutput(output) else { return }
                session.addOutput(output)
                configured = true
            }
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in
            onFace = nil
            if session.isRunning { session.stopRunning() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let onFace, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let face = try? FaceEngine.analyse(buffer) else { return }
        onFace(face)
    }
}
#endif
