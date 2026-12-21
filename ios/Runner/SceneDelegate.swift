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
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    openFile(URLContexts)
  }

  private func openFile(_ contexts: Set<UIOpenURLContext>) {
    if let url = contexts.first(where: { $0.url.isFileURL })?.url {
      PortableFiles.shared.open(url)
    }
  }
}
