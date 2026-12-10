import UIKit
import WebKit

// Serve bundled pages under one private origin so workers, reloads and game links work offline.
final class GameController: UIViewController, WKURLSchemeHandler, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, URLSessionTaskDelegate, WKNavigationDelegate, WKUIDelegate {
    private var game: WKWebView!
    private var pending: URL?
    private var loaded = false
    override func loadView() {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(self, forURLScheme: "kamisado-app")
        config.userContentController.add(self, name: "device")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "turnProvider")
        game = WKWebView(frame: .zero, configuration: config)
        game.navigationDelegate = self
        game.uiDelegate = self
        view = game
        game.load(URLRequest(url: URL(string: "kamisado-app://localhost/")!))
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "localhost" else {task.didFailWithError(URLError(.badURL)); return}
        let files = ["/": ("index.html","text/html"), "/mobile.js": ("mobile.js","application/javascript"),
                     "/style.css": ("style.css","text/css"), "/realistic.css": ("realistic.css","text/css")]
        guard let file = files[url.path.isEmpty ? "/" : url.path],
              let path = Bundle.main.url(forResource: file.0, withExtension: nil, subdirectory: "public"),
              let data = try? Data(contentsOf: path) else {task.didFailWithError(URLError(.fileDoesNotExist)); return}
        task.didReceive(URLResponse(url: url, mimeType: file.1, expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
        decisionHandler(action.request.url?.scheme == "kamisado-app" && action.request.url?.host == "localhost" ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        if let url = pending { pending = nil; open(url) }
    }
    func open(_ url: URL) {
        guard url.scheme == "kamisado", url.host == "join", url.absoluteString.count <= 16384 else {return}
        guard loaded else {pending = url; return}
        game.callAsyncJavaScript("dispatchEvent(new CustomEvent('kamisado-invitation', {detail: url}))",
                                 arguments: ["url":url.absoluteString], in: nil, in: .page, completionHandler: nil)
    }
    func userContentController(_ controller: WKUserContentController, didReceive msg: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard msg.name == "turnProvider", msg.frameInfo.isMainFrame,
              msg.frameInfo.securityOrigin.protocol == "kamisado-app", msg.frameInfo.securityOrigin.host == "localhost",
              let data = msg.body as? [String:Any], let raw = data["url"] as? String, raw.count < 8192,
              let url = URL(string: raw), url.scheme == "https", url.port == nil,
              url.user == nil, url.password == nil, url.fragment == nil,
              let host = url.host, host.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.metered\.live$"#,
                                              options: .regularExpression) != nil,
              let method = data["method"] as? String,
              (method == "POST" && url.path == "/api/v1/turn/credential") ||
              (method == "GET" && url.path == "/api/v1/turn/credentials")
        else {replyHandler(nil, "Invalid provider request."); return}
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        if method == "POST" {
            guard let body = data["data"] as? [String:Any], let seconds = body["expiryInSeconds"] as? Int,
                  (3600...172800).contains(seconds) else {replyHandler(nil, "Invalid lifetime."); return}
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["expiryInSeconds":seconds, "label":"Kamisado match"])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        session.dataTask(with: request) { body, response, error in
            defer { session.finishTasksAndInvalidate() }
            DispatchQueue.main.async {
                guard error == nil, let response = response as? HTTPURLResponse,
                      let body = body, body.count <= 65536 else {replyHandler(nil, "Provider unavailable."); return}
                replyHandler(["status": response.statusCode, "data": String(decoding: body, as: UTF8.self)], nil)
            }
        }.resume()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func userContentController(_ controller: WKUserContentController, didReceive msg: WKScriptMessage) {
        guard msg.frameInfo.isMainFrame, msg.frameInfo.securityOrigin.protocol == "kamisado-app",
              msg.frameInfo.securityOrigin.host == "localhost", let data = msg.body as? [String:String],
              let link = data["url"], let url = URL(string: link) else {return}
        if data["action"] == "open", ["http","https"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
        if data["action"] == "share" {
            let sheet = UIActivityViewController(activityItems:[link], applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = view
            sheet.popoverPresentationController?.sourceRect = CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1)
            present(sheet,animated:true)
        }
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ()->Void) {
        let dialog = UIAlertController(title:"Kamisado", message:message, preferredStyle:.alert)
        dialog.addAction(UIAlertAction(title:"OK",style:.default){_ in completionHandler()})
        present(dialog,animated:true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool)->Void) {
        let dialog = UIAlertController(title:"Kamisado", message:message, preferredStyle:.alert)
        dialog.addAction(UIAlertAction(title:"Cancel",style:.cancel){_ in completionHandler(false)})
        dialog.addAction(UIAlertAction(title:"Continue",style:.default){_ in completionHandler(true)})
        present(dialog,animated:true)
    }
}
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    let controller = GameController()
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else {return}
        window = UIWindow(windowScene: scene)
        window?.rootViewController = controller
        window?.makeKeyAndVisible()
        if let url = options.urlContexts.first?.url {controller.open(url)}
    }
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url {controller.open(url)}
    }
}
