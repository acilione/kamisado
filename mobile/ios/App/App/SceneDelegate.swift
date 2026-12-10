import SwiftUI
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let game = GameSession()
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.rootViewController = UIHostingController(rootView: GameScreen(game: game))
        window.makeKeyAndVisible()
        if let url = options.urlContexts.first?.url { game.open(url) } else { game.reset() }
    }
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { game.open(url) }
    }
    func sceneDidEnterBackground(_ scene: UIScene) { game.suspend(true) }
    func sceneWillEnterForeground(_ scene: UIScene) { game.suspend(false) }
    func sceneDidDisconnect(_ scene: UIScene) { game.stop() }
}
