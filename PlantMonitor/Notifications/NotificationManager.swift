import Foundation
import UserNotifications

/// Local notifications for dry plants and watering reminders.
/// No server/APNs — these are scheduled on-device (best-effort; see README).
enum NotificationManager {
    static func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Fires a "needs water" notification for each sensor below `threshold`.
    /// De-duplicates by entity so a plant doesn't spam while it stays dry.
    static func notifyDryPlants(_ sensors: [MoistureSensor], threshold: Double) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier)

        for sensor in sensors {
            guard let value = sensor.value else { continue }
            let id = "dry-\(sensor.id)"
            if value < threshold {
                guard !pending.contains(id) else { continue }
                let content = UNMutableNotificationContent()
                content.title = "🌱 \(sensor.name) is dry"
                content.body = "Moisture is \(Int(value.rounded()))% — time to water."
                content.sound = .default
                let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
                try? await center.add(request)
            } else {
                // Recovered — clear so it can alert again next time it dries out.
                center.removePendingNotificationRequests(withIdentifiers: [id])
                center.removeDeliveredNotifications(withIdentifiers: [id])
            }
        }
    }

    /// Schedules a watering reminder `intervalDays` after the last watering.
    static func scheduleWateringReminder(plantName: String, entityId: String, fireDate: Date) {
        let center = UNUserNotificationCenter.current()
        let id = "water-\(entityId)"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard fireDate > .now else { return }

        let content = UNMutableNotificationContent()
        content.title = "💧 Time to water \(plantName)"
        content.body = "It's been a while since the last watering."
        content.sound = .default

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
