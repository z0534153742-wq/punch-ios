import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Notifier.registerCategories()
        Notifier.refreshPermission()
        // Created now so iOS can wake the app in the background for the geofence.
        if Store.hasHome { Geo.shared.register() } else { _ = Geo.shared }

        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = WebViewController()
        w.makeKeyAndVisible()
        window = w
        return true
    }

    // Show banners even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if #available(iOS 14.0, *) { completionHandler([.banner, .list, .sound]) }
        else { completionHandler([.alert, .sound]) }
    }

    // A button on a notification, tapped with the app open or closed.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.actionIdentifier
        if id == UNNotificationDefaultActionIdentifier || id == UNNotificationDismissActionIdentifier {
            WebViewController.current?.refresh(then: "__tcSync")
        } else if let vc = WebViewController.current {
            vc.handleAction(id)
        } else {
            Notifier.handle(action: id)
        }
        completionHandler()
    }
}
