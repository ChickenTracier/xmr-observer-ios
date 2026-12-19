import SwiftUI
import SwiftData
import UIKit
import BackgroundTasks
import UserNotifications

enum PrimaryTab: String, Hashable {
    case overview, activity, analytics, raffle, settings
}

struct Route: Sendable {
    let kind: String
    let subject: String
    let profile: String
    let chain: String
}

@MainActor @Observable
final class NavigationState {
    static let shared = NavigationState()
    var tab: PrimaryTab = .overview
    var route: Route?
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let kindCode = info["kind"] as? String else { return }
        let route = Route(kind: kindCode, subject: info["subject"] as? String ?? "",
                          profile: info["profile"] as? String ?? "", chain: info["chain"] as? String ?? "")
        await MainActor.run {
            let navigation = NavigationState.shared
            navigation.route = route
            let kind = EventKind(rawValue: route.kind)
            if kind?.isRaffle == true { navigation.tab = .raffle }
            else if let kind, [EventKind.daily,.weekly,.monthly,.orphanRate].contains(kind) { navigation.tab = .analytics }
            else { navigation.tab = .activity }
        }
    }
}

@main
struct XMRObserverApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scene
    private let container: ModelContainer?
    private static let taskID = (Bundle.main.bundleIdentifier ?? "app.xmrobserver.monitor") + ".refresh"

    init() {
        let schema = Schema([MinerProfile.self, StoredFeed.self, StoredEvent.self])
        #if DEBUG
        if let id = UITestScenario.id {
            let location = FileManager.default.temporaryDirectory.appending(path: "\(id).store")
            container = try? ModelContainer(for: schema, configurations: ModelConfiguration(url: location))
            return
        }
        #endif
        container = try? ModelContainer(for: schema)
    }

    var body: some Scene {
        WindowGroup {
            if let container {
                DashboardRoot()
                    .modelContainer(container)
                    .tint(Color(red: 0.86, green: 0.33, blue: 0.09))
                    .onOpenURL { url in
                        if url.scheme == "xmrobserver" {
                            NavigationState.shared.tab = PrimaryTab(rawValue: url.host ?? "") ?? .overview
                        }
                    }
            } else {
                ContentUnavailableView("Storage unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text("Restart the app to reopen the monitoring database."))
            }
        }
        .onChange(of: scene) { _, phase in
            if phase == .background { Self.schedule() }
        }
        .backgroundTask(.appRefresh(Self.taskID)) {
            await Self.refreshInBackground(container)
        }
    }

    @MainActor
    private static func refreshInBackground(_ container: ModelContainer?) async {
        schedule()
        if let container {
            try? await Monitoring.shared.refreshSubscribed(container.mainContext)
        }
    }

    private static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date.now.addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
