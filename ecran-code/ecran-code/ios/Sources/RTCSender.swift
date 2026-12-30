import Foundation
import WebRTC

/// Envoie la vidéo au navigateur. Les rappels arrivent sur le thread principal.
final class RTCSender: NSObject {
    var onSignal: (([String: Any]) -> Void)?
    var onState: ((RTCPeerConnectionState) -> Void)?
    var onError: ((String) -> Void)?

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    private let connection: RTCPeerConnection
    private let source: RTCVideoSource
    private let capturer: RTCVideoCapturer
    private var pending: [RTCIceCandidate] = []
    private var hasAnswer = false
    private let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)

    init?(iceServers: [[String: Any]]) {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        config.iceServers = iceServers.compactMap { server in
            guard let urls = server["urls"] as? [String] else { return nil }
            return RTCIceServer(urlStrings: urls,
                                username: server["username"] as? String,
                                credential: server["credential"] as? String)
        }
        let none = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = Self.factory.peerConnection(with: config, constraints: none, delegate: nil) else {
            return nil
        }
        self.connection = connection
        source = Self.factory.videoSource()
        capturer = RTCVideoCapturer(delegate: source)
        super.init()

        connection.delegate = self
        let track = Self.factory.videoTrack(with: source, trackId: "ecran")
        let options = RTCRtpTransceiverInit()
        options.direction = .sendOnly
        if let sender = connection.addTransceiver(with: track, init: options)?.sender {
            let parameters = sender.parameters
            parameters.encodings.first?.maxBitrateBps = NSNumber(value: 5_000_000)
            sender.parameters = parameters
        }
    }

    func push(_ frame: RTCVideoFrame) {
        source.capturer(capturer, didCapture: frame)
    }

    func makeOffer() {
        connection.offer(for: constraints) { [weak self] sdp, error in
            guard let self else { return }
            guard let sdp else { self.fail(error); return }
            self.connection.setLocalDescription(sdp) { [weak self] error in
                if let error { self?.fail(error); return }
                self?.signal(["type": "offer", "sdp": sdp.sdp])
            }
        }
    }

    func setAnswer(_ sdp: String) {
        connection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error { self.fail(error); return }
                self.hasAnswer = true
                self.pending.forEach(self.add)
                self.pending = []
            }
        }
    }

    func addCandidate(_ json: [String: Any]) {
        guard let sdp = json["candidate"] as? String, !sdp.isEmpty else { return }
        let index = (json["sdpMLineIndex"] as? NSNumber)?.int32Value ?? 0
        let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: index, sdpMid: json["sdpMid"] as? String)
        if hasAnswer { add(candidate) } else { pending.append(candidate) }
    }

    func close() {
        onSignal = nil
        onState = nil
        onError = nil
        connection.close()
    }

    private func add(_ candidate: RTCIceCandidate) {
        connection.add(candidate) { _ in }
    }

    private func signal(_ message: [String: Any]) {
        DispatchQueue.main.async { self.onSignal?(message) }
    }

    private func fail(_ error: Error?) {
        DispatchQueue.main.async { self.onError?(error?.localizedDescription ?? "inconnue") }
    }
}

extension RTCSender: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        var json: [String: Any] = ["candidate": candidate.sdp, "sdpMLineIndex": Int(candidate.sdpMLineIndex)]
        if let mid = candidate.sdpMid { json["sdpMid"] = mid }
        signal(["type": "candidate", "candidate": json])
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async { self.onState?(newState) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
