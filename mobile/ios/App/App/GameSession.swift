import UIKit
import WebKit
import Combine

struct GameArt: Decodable {
    let squares: [[String]], palette: [String: String], symbols: [String: String], levels: [String]
}
struct Tower: Decodable { let player: String, color: String, sumo: Int }
struct Move: Decodable {
    let fromR: Int, fromC: Int, toR: Int, toC: Int
    var source: Int { fromR * 8 + fromC }
    var destination: Int { toR * 8 + toC }
}
struct MatchClock: Decodable { let enabled: Bool, remaining: [String: Double], lastTimestamp: Double? }
struct Position: Decodable {
    let board: [[Tower?]], turn: String, requiredColor: String?, winner: String?, roundWinner: String?
    let roundState: String, round: Int, scores: [String: Int], finished: Bool
    let confirmations: [String], timer: MatchClock, defender: String?
    struct Computer: Decodable { let level: Int }
    let computer: Computer?
}
struct BoardPacket: Decodable {
    let state: Position, color: String?, legal: [Move]
    let received = ProcessInfo.processInfo.systemUptime
    private enum CodingKeys: String, CodingKey { case state, color, legal }
}
struct Invitation: Decodable { let link: String, size: Int, dots: [Int] }
enum MenuMode: String, CaseIterable { case computer = "Computer", host = "Host game", join = "Join game" }
enum SheetItem: Identifiable {
    case share(String), legacy
    var id: String { switch self { case .share: return "share"; case .legacy: return "legacy" } }
}

final class GameSession: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    @Published var art: GameArt?
    @Published var board: BoardPacket?
    @Published var invitation: Invitation?
    @Published var mode = MenuMode.computer
    @Published var note = ""
    @Published var busy = false
    @Published var deadline: Double?
    @Published var sheet: SheetItem?
    @Published var incoming: URL?
    @Published var reply: String?
    @Published private(set) var runtime: WKWebView?
    private var engineURL: URL?
    private var handle: Int32 = 0
    private var pending: URL?
    private var origin = ""
    private var settings: [String: Any] = [:]
    private var suspended = false
    private var waitingForInvite = false

    func reset(_ message: String = "") {
        stop()
        art = nil; board = nil; invitation = nil; busy = false; sheet = nil
        origin = ""; deadline = nil; waitingForInvite = false; incoming = nil; reply = nil
        note = message.isEmpty ? "Loading the game…" : message
        guard let assets = Bundle.main.resourceURL?.appendingPathComponent("public"),
              let state = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            note = "Game files unavailable."; return
        }
        let id = GameOpen(assets.path, state.appendingPathComponent("tunnl").path)
        guard id != 0 else { note = "Could not open the game engine. Please reopen Kamisado."; return }
        handle = id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            while let event = GameNext(id) {
                let data = Data(bytes: event, count: strlen(event))
                GameFree(event)
                DispatchQueue.main.sync { [weak self] in
                    guard let self = self, self.handle == id,
                          let packets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
                    for packet in packets {
                        guard self.handle == id, let kind = packet["kind"] as? String else { break }
                        switch kind {
                        case "engine":
                            if let raw = packet["value"] as? String, let url = URL(string: raw) { self.load(url) }
                        case "hosted":
                            guard let address = packet["value"] as? String else { return }
                            self.origin = address
                            self.command(["action": "start", "settings": self.settings])
                        case "failed": self.reset(packet["value"] as? String ?? "Could not start the invitation.")
                        case "command":
                            if let cmd = packet["value"] as? [String: Any] { self.command(cmd) }
                        case "notice": self.note = packet["value"] as? String ?? ""
                        default: break
                        }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                if self?.handle == id { self?.reset("The connection was interrupted. Start a new match.") }
            }
        }
    }

    private func load(_ url: URL) {
        engineURL = url
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "nativeGame")
        // A loopback origin can lack randomUUID on older WebKit even when getRandomValues is available.
        let bootstrap = """
        if (!crypto.randomUUID) {
            crypto.randomUUID = () => {
                const b = crypto.getRandomValues(new Uint8Array(16));
                b[6] = (b[6] & 15) | 64; b[8] = (b[8] & 63) | 128;
                const hex = Array.from(b, n => n.toString(16).padStart(2, '0')).join('');
                return [hex.slice(0,8),hex.slice(8,12),hex.slice(12,16),hex.slice(16,20),hex.slice(20)].join('-');
            };
        }
        """
        config.userContentController.addUserScript(WKUserScript(source: bootstrap, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        runtime = view
        view.navigationDelegate = self
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.load(URLRequest(url: url))
    }

    func stop() {
        let old = handle
        handle = 0
        engineURL = nil
        runtime?.configuration.userContentController.removeScriptMessageHandler(forName: "nativeGame")
        runtime?.navigationDelegate = nil
        runtime?.stopLoading()
        runtime = nil
        if old != 0 { GameClose(old) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(webView === runtime && action.targetFrame?.isMainFrame != false &&
                        action.request.url == engineURL ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === runtime, let url = engineURL, webView.url == url else { return }
        // The script may publish its first snapshot before WebKit commits the main frame.
        webView.callAsyncJavaScript("if (!window.gameCommand) throw Error('engine'); window.gameCommand({action:'ready'})",
                                    arguments: [:], in: nil, in: .page) { [weak self, weak webView] result in
            if case .failure = result, let self = self, let webView = webView, self.runtime === webView {
                self.note = "Could not initialize the bundled game engine."
            }
        }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === runtime { reset("The game engine closed. Start a new match.") }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === runtime { note = "Could not load the game engine. Please reopen Kamisado." }
    }
    func command(_ cmd: [String: Any]) {
        guard let view = runtime, art != nil else { return }
        view.callAsyncJavaScript("window.gameCommand(command)", arguments: ["command": cmd], in: nil, in: .page) { [weak self, weak view] result in
            if case .failure = result, let self = self, let view = view, self.runtime === view {
                self.busy = false; self.note = "The game could not complete that action."
            }
        }
    }
    func userContentController(_ controller: WKUserContentController, didReceive msg: WKScriptMessage) {
        guard msg.webView === runtime, msg.frameInfo.isMainFrame, let url = engineURL,
              msg.frameInfo.request.url == url || msg.webView?.url == url,
              let raw = msg.body as? String, raw.utf8.count <= 262144,
              let packet = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let kind = packet["kind"] as? String else { return }
        let value = packet["value"]
        func decode<T: Decodable>(_ type: T.Type) -> T? {
            guard let obj = value, JSONSerialization.isValidJSONObject(obj),
                  let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }
        switch kind {
        case "ready":
            guard art == nil else { return }
            art = decode(GameArt.self)
            if art == nil { note = "Could not read the bundled board artwork."; return }
            if note == "Loading the game…" { note = "" }
            if suspended { suspend(true) }
            if let url = pending { pending = nil; mode = .join; join(url.absoluteString, relay: "") }
        case "board":
            guard let update = decode(BoardPacket.self), update.state.board.count == 8,
                  update.state.board.allSatisfy({ $0.count == 8 }) else { note = "Unreadable board."; return }
            board = update; busy = false; note = ""
            if update.state.roundState == "waiting_start", !origin.isEmpty, !waitingForInvite {
                waitingForInvite = true; command(["action": "invite", "value": origin])
            }
        case "invitation": invitation = decode(Invitation.self)
        case "roundDeadline": deadline = value as? Double
        case "guestFrame":
            if let frame = value as? [String: Any], let id = frame["session"] as? String,
               let obj = frame["frame"], let data = try? JSONSerialization.data(withJSONObject: obj),
               let json = String(data: data, encoding: .utf8) { GameFrame(handle, id, json) }
        case "browser":
            if let link = value as? String, let url = URL(string: link), ["https","http"].contains(url.scheme ?? ""), url.host != nil {
                UIApplication.shared.open(url)
            }
        case "reply": reply = value as? String
        case "menu": reset(value as? String ?? "")
        case "error", "notice": if kind == "error" { busy = false }; note = value as? String ?? ""
        default: break
        }
    }
    func start(settings: [String: Any], provider: String) {
        guard !busy, art != nil else { return }
        self.settings = settings; busy = true; note = ""
        if mode == .computer { command(["action": "start", "settings": settings]) }
        else { note = "Connecting to the invitation service…"; GameHost(handle, provider) }
    }
    func join(_ link: String, relay: String) {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { note = "Paste your friend’s invitation."; return }
        command(["action": "join", "value": link, "relayJson": relay])
    }
    func open(_ url: URL) {
        guard url.scheme == "kamisado", url.host == "join", url.absoluteString.utf8.count <= 16384 else { return }
        if board != nil || busy || sheet != nil { incoming = url; return }
        accept(url)
    }
    func accept(_ url: URL) { pending = url; mode = .join; reset() }
    func suspend(_ value: Bool) { suspended = value; command(["action": "suspend", "suspended": value]) }
}
