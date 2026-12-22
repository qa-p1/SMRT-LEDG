import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    openFile(connectionOptions.urlContexts)
    if let item = connectionOptions.shortcutItem { LaunchTasks.shared.choose(item.type) }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    openFile(URLContexts)
  }

  override func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    LaunchTasks.shared.choose(shortcutItem.type)
    completionHandler(true)
  }

  /// The phone keeps a picture of the app for its list of open apps. It must not show any figures.
  private var cover: UIView?

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    guard cover == nil, let window = (scene as? UIWindowScene)?.windows.first else { return }
    let view = UIView(frame: window.bounds)
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.backgroundColor = UIColor(red: 0.06, green: 0.24, blue: 0.24, alpha: 1)
    window.addSubview(view)
    cover = view
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    super.sceneWillEnterForeground(scene)
    cover?.removeFromSuperview()
    cover = nil
  }

  private func openFile(_ contexts: Set<UIOpenURLContext>) {
    if let url = contexts.first(where: { $0.url.isFileURL })?.url {
      PortableFiles.shared.open(url)
    }
  }
}
