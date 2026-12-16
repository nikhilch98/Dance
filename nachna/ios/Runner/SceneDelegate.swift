import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)

    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      if let urlContext = connectionOptions.urlContexts.first {
        appDelegate.handleDeepLink(url: urlContext.url)
      }
      for userActivity in connectionOptions.userActivities {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
           let url = userActivity.webpageURL {
          appDelegate.handleDeepLink(url: url)
          break
        }
      }
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    if let url = URLContexts.first?.url,
       let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      appDelegate.handleDeepLink(url: url)
    }
  }

  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    super.scene(scene, continue: userActivity)
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
       let url = userActivity.webpageURL,
       let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      appDelegate.handleDeepLink(url: url)
    }
  }
}
