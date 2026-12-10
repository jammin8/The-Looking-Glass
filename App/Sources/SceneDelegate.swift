import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var rootViewController: PortraitViewController?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        let controller = PortraitViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()

        self.window = window
        self.rootViewController = controller
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        UIApplication.shared.isIdleTimerDisabled = true
        rootViewController?.handleSceneDidBecomeActive()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        rootViewController?.handleSceneWillResignActive()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        rootViewController?.handleSceneDidEnterBackground()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        rootViewController?.handleSceneDidDisconnect()
        rootViewController = nil
        window = nil
    }
}
