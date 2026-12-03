import AVFoundation
import Vision
import HonkSpineCore

struct VisionOverlay {
    let faceBox: CGRect?
    let leftEye: CGPoint?
    let rightEye: CGPoint?
    let eyeCenterY: Double?
}

struct VisionPostureAnalyzer {
    func analyze(_ buffer: CVPixelBuffer) throws -> (PostureMetrics, VisionOverlay) {
        let luma = brightness(buffer)
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        let faces = VNDetectFaceRectanglesRequest()
        if VNDetectFaceRectanglesRequest.supportedRevisions.contains(3) { faces.revision = 3 }
        try handler.perform([faces])
        guard let face = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else {
            return (
                PostureMetrics(eyeCenterY: nil, ipd: nil, faceMidY: 0, faceHeight: 0, rollDeg: 0,
                               yawDeg: 0, confidence: 0, lumaMean: luma),
                VisionOverlay(faceBox: nil, leftEye: nil, rightEye: nil, eyeCenterY: nil)
            )
        }
        let box = face.boundingBox
        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = [face]
        try? handler.perform([landmarks])
        let eyes = landmarks.results?.first?.landmarks
        let aspect = Double(CVPixelBufferGetWidth(buffer)) / Double(CVPixelBufferGetHeight(buffer))
        func normalizedCenter(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
            guard let region, region.pointCount > 0 else { return nil }
            let points = region.normalizedPoints
            let x = points.reduce(0) { $0 + $1.x } / Double(points.count)
            let y = points.reduce(0) { $0 + $1.y } / Double(points.count)
            return CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
        }
        let leftRaw = normalizedCenter(eyes?.leftPupil) ?? normalizedCenter(eyes?.leftEye)
        let rightRaw = normalizedCenter(eyes?.rightPupil) ?? normalizedCenter(eyes?.rightEye)
        var ipd: Double?, eyeY: Double?
        if let leftRaw, let rightRaw {
            ipd = hypot((leftRaw.x - rightRaw.x) * aspect, leftRaw.y - rightRaw.y)
            eyeY = (leftRaw.y + rightRaw.y) / 2
        }
        let metrics = PostureMetrics(eyeCenterY: eyeY, ipd: ipd, faceMidY: box.midY, faceHeight: box.height,
                                     rollDeg: (face.roll?.doubleValue ?? 0) * 180 / .pi,
                                     yawDeg: (face.yaw?.doubleValue ?? 0) * 180 / .pi,
                                     confidence: Double(face.confidence), lumaMean: luma)
        let overlay = VisionOverlay(faceBox: box, leftEye: leftRaw, rightEye: rightRaw, eyeCenterY: eyeY)
        return (metrics, overlay)
    }

    private func brightness(_ buffer: CVPixelBuffer) -> Double {
        guard CVPixelBufferGetPlaneCount(buffer) > 0,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return 0 }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return 0 }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        var sum = 0, count = 0
        for y in stride(from: 0, to: CVPixelBufferGetHeightOfPlane(buffer, 0), by: 16) {
            for x in stride(from: 0, to: CVPixelBufferGetWidthOfPlane(buffer, 0), by: 16) {
                sum += Int(bytes[y * row + x]); count += 1
            }
        }
        return Double(sum) / Double(max(count, 1))
    }
}
