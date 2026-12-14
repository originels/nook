#if !APPSTORE
import CoreML
import CoreImage
import Vision

/// Face recognition with an ArcFace Core ML model: detect, align on five points, embed.
/// The model is not shipped with Nook; it is read from Application Support.
enum FaceEngine {
    static var modelURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook/models/ArcFace.mlpackage", isDirectory: true)
    }

    static var isModelInstalled: Bool { FileManager.default.fileExists(atPath: modelURL.path) }

    struct Face {
        let embedding: [Float]
        /// Eye opening (height / width), averaged over both eyes. Drops during a blink.
        let eyeOpening: CGFloat
    }

    private static let ciContext = CIContext()
    private static var cached: MLModel?
    private static let lock = NSLock()

    private static func model() throws -> MLModel {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let compiled = try MLModel.compileModel(at: modelURL)
        let model = try MLModel(contentsOf: compiled)
        cached = model
        return model
    }

    /// The largest face of the frame, or nil when there is none big enough to judge.
    static func analyse(_ buffer: CVPixelBuffer) throws -> Face? {
        let request = VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              face.boundingBox.width > 0.15,
              let marks = face.landmarks,
              let leftEye = marks.leftEye, let rightEye = marks.rightEye,
              let nose = marks.noseCrest ?? marks.nose,
              let lips = marks.outerLips else { return nil }

        let image = CIImage(cvPixelBuffer: buffer)
        let size = image.extent.size
        func points(_ r: VNFaceLandmarkRegion2D) -> [CGPoint] { r.pointsInImage(imageSize: size) }
        func centre(_ p: [CGPoint]) -> CGPoint {
            CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
        }
        func opening(_ p: [CGPoint]) -> CGFloat {
            let xs = p.map(\.x), ys = p.map(\.y)
            let width = (xs.max() ?? 0) - (xs.min() ?? 0)
            return width > 0 ? ((ys.max() ?? 0) - (ys.min() ?? 0)) / width : 0
        }

        let eyes = [centre(points(leftEye)), centre(points(rightEye))].sorted { $0.x < $1.x }
        let mouth = points(lips)
        guard let mouthLeft = mouth.min(by: { $0.x < $1.x }), let mouthRight = mouth.max(by: { $0.x < $1.x }),
              let noseTip = points(nose).min(by: { $0.y < $1.y }) else { return nil }

        // Canonical ArcFace positions in a 112×112 image, flipped to Core Image's bottom-left origin.
        let target: [CGPoint] = [(38.29, 51.70), (73.53, 51.50), (56.03, 71.74), (41.55, 92.37), (70.73, 92.20)]
            .map { CGPoint(x: $0.0, y: 112 - $0.1) }
        let source = [eyes[0], eyes[1], noseTip, mouthLeft, mouthRight]

        // Least-squares similarity transform (rotation, uniform scale, translation).
        let s = centre(source), t = centre(target)
        var a: CGFloat = 0, b: CGFloat = 0, norm: CGFloat = 0
        for (p, q) in zip(source, target) {
            let x = p.x - s.x, y = p.y - s.y, u = q.x - t.x, v = q.y - t.y
            a += x * u + y * v
            b += x * v - y * u
            norm += x * x + y * y
        }
        guard norm > 0 else { return nil }
        a /= norm; b /= norm
        let transform = CGAffineTransform(a: a, b: b, c: -b, d: a,
                                          tx: t.x - (a * s.x - b * s.y), ty: t.y - (b * s.x + a * s.y))

        let aligned = image.transformed(by: transform).cropped(to: CGRect(x: 0, y: 0, width: 112, height: 112))
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 112, 112, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        guard let out else { return nil }
        ciContext.render(aligned, to: out)

        let input = try MLDictionaryFeatureProvider(dictionary: ["input_image": MLFeatureValue(pixelBuffer: out)])
        guard let array = try model().prediction(from: input).featureValue(for: "embedding")?.multiArrayValue
        else { return nil }
        var vector = (0..<array.count).map { array[$0].floatValue }
        let length = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        guard length > 0 else { return nil }
        vector = vector.map { $0 / length }

        return Face(embedding: vector, eyeOpening: (opening(points(leftEye)) + opening(points(rightEye))) / 2)
    }

    /// Cosine similarity of two unit vectors.
    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        a.count == b.count ? zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } : 0
    }
}
#endif
