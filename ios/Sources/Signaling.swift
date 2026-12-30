import Foundation

/// Petit canal de messages JSON avec le serveur de codes.
final class Signaling {
    var onMessage: (([String: Any]) -> Void)?
    var onClose: (() -> Void)?

    private let task: URLSessionWebSocketTask
    private var closed = false

    init(url: URL) {
        task = URLSession.shared.webSocketTask(with: url)
    }

    /// Accepte "mon-site.fr", "https://mon-site.fr/" ou "http://192.168.1.20:3000".
    static func socketURL(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty else { return nil }
        switch parts.scheme?.lowercased() {
        case "https", "wss": parts.scheme = "wss"
        case "http", "ws": parts.scheme = "ws"
        default: return nil
        }
        parts.path = "/ws"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    func connect() {
        task.resume()
        receive()
    }

    func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    func close() {
        closed = true
        task.cancel(with: .normalClosure, reason: nil)
    }

    private func receive() {
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                switch result {
                case .failure:
                    self.closed = true
                    self.onClose?()
                case .success(let message):
                    if case .string(let text) = message,
                       let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
                        self.onMessage?(json)
                    }
                    self.receive()
                }
            }
        }
    }
}
