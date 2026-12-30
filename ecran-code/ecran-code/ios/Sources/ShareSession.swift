import Foundation
import WebRTC

/// Enchaîne les étapes : code -> choix de l'écran -> connexion au navigateur.
/// Tout l'état est lu et modifié sur le thread principal.
final class ShareSession: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var message = ""

    private var signaling: Signaling?
    private var sender: RTCSender?
    private var capture: ScreenCapture?

    func start(server: String, code: String) {
        guard !isActive else { return }
        guard let url = Signaling.socketURL(from: server) else {
            message = "L'adresse du serveur n'est pas valide."
            return
        }
        isActive = true
        message = "Vérification du code…"

        let signaling = Signaling(url: url)
        self.signaling = signaling
        signaling.onMessage = { [weak self] in self?.handle($0) }
        signaling.onClose = { [weak self] in self?.stop(message: "Connexion au serveur perdue.") }
        signaling.connect()
        signaling.send(["type": "join", "code": code])
    }

    func stop() { stop(message: "Partage arrêté.") }

    private func stop(message: String) {
        guard isActive else { return }
        isActive = false
        self.message = message
        capture?.stop()
        sender?.close()
        signaling?.close()
        capture = nil
        sender = nil
        signaling = nil
    }

    private func handle(_ msg: [String: Any]) {
        guard isActive else { return }
        switch msg["type"] as? String {
        case "error":
            stop(message: msg["reason"] as? String == "too-many"
                ? "Trop d'essais. Attends une minute."
                : "Code faux ou expiré.")
        case "joined":
            prepare(iceServers: msg["iceServers"] as? [[String: Any]] ?? [])
        case "answer":
            if let sdp = msg["sdp"] as? String { sender?.setAnswer(sdp) }
        case "candidate":
            if let candidate = msg["candidate"] as? [String: Any] { sender?.addCandidate(candidate) }
        case "peer-left":
            stop(message: "Le navigateur a arrêté le partage.")
        default:
            break
        }
    }

    private func prepare(iceServers: [[String: Any]]) {
        message = "Choisis de partager tout l'écran."
        guard let sender = RTCSender(iceServers: iceServers) else {
            stop(message: "Impossible de préparer la connexion vidéo.")
            return
        }
        self.sender = sender
        sender.onSignal = { [weak self] in self?.signaling?.send($0) }
        sender.onState = { [weak self] state in
            guard let self, self.isActive else { return }
            switch state {
            case .connected: self.message = "En direct. Tu peux quitter l'app, le partage continue."
            case .disconnected: self.message = "Réseau instable…"
            case .failed: self.stop(message: "Connexion impossible. Un des réseaux demande sans doute un relais (TURN).")
            default: break
            }
        }
        sender.onError = { [weak self] in self?.stop(message: "Erreur vidéo : \($0)") }

        let capture = ScreenCapture()
        self.capture = capture
        capture.onFrame = { [weak sender] in sender?.push($0) }
        capture.onStarted = { [weak self] in
            self?.message = "Connexion au navigateur…"
            self?.sender?.makeOffer()
        }
        capture.onStopped = { [weak self] error in
            self?.stop(message: error.map { "Capture arrêtée : \($0)" } ?? "Partage annulé.")
        }
        capture.pick()
    }
}
