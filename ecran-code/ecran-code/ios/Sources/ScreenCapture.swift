import CoreMedia
import ScreenCaptureKit
import WebRTC

/// Capture tout l'écran avec ScreenCaptureKit (iOS 27) et fournit des images à WebRTC.
final class ScreenCapture: NSObject {
    var onFrame: ((RTCVideoFrame) -> Void)?
    var onStarted: (() -> Void)?
    /// `nil` : la personne a annulé. Sinon, la raison de l'arrêt.
    var onStopped: ((String?) -> Void)?

    /// Cadre carré : l'image y tient en portrait comme en paysage, les bords sont ensuite coupés.
    private let side = 1600
    private let queue = DispatchQueue(label: "capture")

    // Lus et modifiés sur le thread principal.
    private var stream: SCStream?
    private var stopped = false
    // Lus et modifiés sur `queue`.
    private var lastFrame: RTCVideoFrame?
    private var timer: DispatchSourceTimer?

    func pick() {
        Task { @MainActor in
            let picker = SCContentSharingPicker.shared
            guard picker.isAvailable else {
                self.finish("la capture d'écran n'est pas autorisée sur cet appareil.")
                return
            }
            picker.add(self)
            picker.isActive = true
            picker.present()
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        releasePicker()
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.lastFrame = nil
        }
        let stream = self.stream
        self.stream = nil
        Task { try? await stream?.stopCapture() }
    }

    private func releasePicker() {
        Task { @MainActor in
            let picker = SCContentSharingPicker.shared
            picker.isActive = false
            picker.remove(self)
        }
    }

    private func finish(_ reason: String?) {
        guard !stopped else { return }
        stop()
        onStopped?(reason)
    }

    private func start(with filter: SCContentFilter) {
        guard !stopped, stream == nil else { return }
        let config = SCStreamConfiguration()
        config.width = side
        config.height = side

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        self.stream = stream
        Task { @MainActor in
            do {
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                try await stream.startCapture()
                guard !self.stopped else {
                    try? await stream.stopCapture()
                    return
                }
                self.releasePicker()
                self.startResending()
                self.onStarted?()
            } catch {
                self.finish(error.localizedDescription)
            }
        }
    }

    /// Un écran immobile ne produit pas d'image : on renvoie la dernière chaque seconde,
    /// sinon le navigateur resterait noir jusqu'au prochain mouvement.
    private func startResending() {
        queue.async {
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in
                guard let self, let last = self.lastFrame else { return }
                let now = Self.now()
                guard now - last.timeStampNs > 900_000_000 else { return }
                self.emit(RTCVideoFrame(buffer: last.buffer, rotation: ._0, timeStampNs: now))
            }
            timer.resume()
            self.timer = timer
        }
    }

    private func emit(_ frame: RTCVideoFrame) {
        lastFrame = frame
        onFrame?(frame)
    }

    private static func now() -> Int64 {
        Int64(CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())) * 1_000_000_000)
    }
}

extension ScreenCapture: SCContentSharingPickerObserver {
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        DispatchQueue.main.async { self.start(with: filter) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async {
            // Une fois la capture lancée, fermer le sélecteur ne doit rien couper.
            if self.stream == nil { self.finish(nil) }
        }
    }

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        DispatchQueue.main.async { self.finish(error.localizedDescription) }
    }
}

extension ScreenCapture: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        DispatchQueue.main.async { self.finish(error.localizedDescription) }
    }
}

extension ScreenCapture: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer),
              let list = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = list.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete
        else { return }

        let bufferWidth = CVPixelBufferGetWidth(pixels)
        let bufferHeight = CVPixelBufferGetHeight(pixels)
        var area = CGRect(x: 0, y: 0, width: bufferWidth, height: bufferHeight)

        // Zone réellement occupée par l'écran dans le cadre carré.
        if let value = info[.contentRect] as? NSDictionary,
           let rect = CGRect(dictionaryRepresentation: value as CFDictionary),
           let scale = info[.scaleFactor] as? CGFloat {
            let scaled = CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                width: rect.width * scale, height: rect.height * scale)
                .intersection(area)
            if scaled.width >= 16, scaled.height >= 16 { area = scaled }
        }

        // Les encodeurs vidéo demandent des dimensions paires.
        let x = Int32(area.minX) & ~1, y = Int32(area.minY) & ~1
        let width = Int32(area.width) & ~1, height = Int32(area.height) & ~1

        let buffer = RTCCVPixelBuffer(pixelBuffer: pixels,
                                      adaptedWidth: width, adaptedHeight: height,
                                      cropWidth: width, cropHeight: height,
                                      cropX: x, cropY: y)
        emit(RTCVideoFrame(buffer: buffer, rotation: ._0, timeStampNs: Self.now()))
    }
}
