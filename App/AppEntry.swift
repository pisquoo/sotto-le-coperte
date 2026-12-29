import SwiftUI
import UserNotifications

@main
struct SottoLeCoperteApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(NightStore.shared)
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Senza opzioni il pulsante lavora in background, anche a telefono bloccato.
        let awake = UNNotificationAction(identifier: "SVEGLIO", title: "Sono ancora sveglio", options: [])
        let up = UNNotificationAction(identifier: "IN_PIEDI", title: "Sono in piedi", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "CONTROLLO", actions: [awake], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "MATTINA", actions: [up], intentIdentifiers: [], options: [])
        ])
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        Task { @MainActor in
            let store = NightStore.shared
            if category == "CONTROLLO", action != UNNotificationDismissActionIdentifier {
                await store.answerAwake()
            } else if category == "MATTINA", action == "IN_PIEDI" {
                store.getUp()
            }
            done()
        }
    }
}
