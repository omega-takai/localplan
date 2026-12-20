import CoreDomain
import CoreFoundation
import Foundation

public struct DarwinDatabaseChangeNotifier: DatabaseChangeNotifying {
    public static let defaultNotificationName = "dev.localplan.databaseDidChange"

    public let notificationName: String

    public init(notificationName: String = DarwinDatabaseChangeNotifier.defaultNotificationName) {
        self.notificationName = notificationName
    }

    public func notifyDatabaseDidChange() {
        let name = CFNotificationName(notificationName as CFString)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            name,
            nil,
            nil,
            true
        )
    }
}
