import AVFoundation
import HonkSpineCore

final class CameraCaptureService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "HonkSpine.camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let analyzer = VisionPostureAnalyzer()
    private var generation = 0, rate = 1.0, previewBoost = false, lastFrame = -Double.infinity
    private var configured = false
    private var activeDeviceID: String?
    private var disconnectObserver: NSObjectProtocol?
    var previewSession: AVCaptureSession { session }
    // Callbacks arrive on the main thread, tagged so pending frames cannot reopen a paused session.
    var onFrame: ((Int, PostureMetrics, VisionOverlay) -> Void)?
    var onRunning: ((Int) -> Void)?
    var onError: ((Int, String) -> Void)?

    override init() {
        super.init()
        disconnectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: nil
        ) { [weak self] note in
            guard let self, let device = note.object as? AVCaptureDevice else { return }
            self.queue.async {
                guard device.uniqueID == self.activeDeviceID else { return }
                let token = self.generation
                self.teardownSession()
                self.fail(token, "当前摄像头已断开，接入新设备后可点「重试摄像头」。")
            }
        }
    }

    deinit {
        if let disconnectObserver { NotificationCenter.default.removeObserver(disconnectObserver) }
    }

    func setRate(_ value: Double) { queue.async { self.rate = value } }

    func setPreviewBoost(_ enabled: Bool) { queue.async { self.previewBoost = enabled } }

    func resetConfiguration() {
        queue.async { self.teardownSession() }
    }

    func stopSynchronously(generation token: Int) {
        queue.sync {
            self.generation = token
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func teardownSession() {
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }
        session.commitConfiguration()
        configured = false
        activeDeviceID = nil
    }

    func setEnabled(_ enabled: Bool, generation token: Int) {
        queue.async {
            self.generation = token
            if !enabled {
                if self.session.isRunning { self.session.stopRunning() }
                return
            }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: self.start(token)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { allowed in
                    self.queue.async {
                        guard self.generation == token else { return }
                        if allowed { self.start(token) } else { self.fail(token, "请在系统设置的「隐私与安全性 → 摄像头」中允许大鹅使用摄像头。") }
                    }
                }
            default: self.fail(token, "请在系统设置的「隐私与安全性 → 摄像头」中开启摄像头权限。")
            }
        }
    }

    private func fail(_ token: Int, _ message: String) {
        DispatchQueue.main.async { self.onError?(token, message) }
    }

    private func start(_ token: Int) {
        if !configured {
            let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external],
                                                          mediaType: .video, position: .unspecified).devices
            guard let device = devices.first(where: { $0.deviceType != .continuityCamera && !$0.isContinuityCamera }),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                fail(token, "未找到可用摄像头，接入后可点「重试摄像头」。"); return
            }
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            session.beginConfiguration()
            guard session.canSetSessionPreset(.vga640x480), session.canAddInput(input) else {
                session.commitConfiguration(); fail(token, "摄像头无法以 640 × 480 工作。"); return
            }
            session.sessionPreset = .vga640x480
            session.addInput(input)
            guard session.canAddOutput(output) else {
                session.removeInput(input); session.commitConfiguration(); fail(token, "摄像头暂时无法输出画面。"); return
            }
            session.addOutput(output)
            output.setSampleBufferDelegate(self, queue: queue)
            session.commitConfiguration()
            configured = true
            activeDeviceID = device.uniqueID
        }
        lastFrame = -.infinity
        session.startRunning()
        if session.isRunning { DispatchQueue.main.async { self.onRunning?(token) } }
        else { teardownSession(); fail(token, "摄像头启动失败，请检查连接后重试。") }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        let effectiveRate = previewBoost ? max(rate, 5.0) : rate
        guard session.isRunning, now - lastFrame >= 1 / effectiveRate, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        let token = generation
        do {
            let (result, overlay) = try analyzer.analyze(pixels)
            DispatchQueue.main.async { self.onFrame?(token, result, overlay) }
        } catch { teardownSession(); fail(token, "画面分析暂时中断，可点「重试摄像头」。") }
    }
}
