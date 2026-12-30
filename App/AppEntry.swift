import SwiftUI
import UserNotifications

@main
struct MorfeoApp: App {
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
        func category(_ id: String, _ action: String, _ title: String, open: Bool = false) -> UNNotificationCategory {
            UNNotificationCategory(
                identifier: id,
                actions: [UNNotificationAction(identifier: action, title: title, options: open ? [.foreground] : [])],
                intentIdentifiers: [], options: [])
        }
        center.setNotificationCategories([
            category("CONTROLLO", "SVEGLIO", "Sono ancora sveglio"),
            category("ZERO", "CONFERMA", "Sono sveglio"),
            category("SPOSTATA", "ALZATO", "Mi alzo adesso", open: true)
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
            switch category {
            case "CONTROLLO" where action != UNNotificationDismissActionIdentifier: await store.answerAwake()
            case "ZERO" where action != UNNotificationDismissActionIdentifier: await store.confirm()
            case "SPOSTATA" where action == "ALZATO": await store.getUp()
            default: break
            }
            done()
        }
    }
}
