import Foundation
import UserNotifications

/// Local notifications for dry plants and watering reminders.
/// No server/APNs — these are scheduled on-device (best-effort; see README).
enum NotificationManager {
    static func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
    }

    // MARK: - Dry alerts

    /// A plant that has alerted must climb this far back above its minimum before it
    /// can alert again, so a reading hovering on the line doesn't alert repeatedly.
    static let rearmMargin: Double = 3

    enum DryAlertAction: Equatable { case alert, rearm, nothing }

    /// Pure decision for one plant: alert on the way down, re-arm on the way back up.
    static func dryAlertAction(value: Double, minimum: Double, alreadyAlerted: Bool) -> DryAlertAction {
        if value < minimum { return alreadyAlerted ? .nothing : .alert }
        if value >= minimum + rearmMargin { return alreadyAlerted ? .rearm : .nothing }
        return .nothing
    }

    /// Fires one "needs water" notification when a plant drops below its own ideal
    /// minimum, and nothing more until it has recovered.
    ///
    /// Which plants have already alerted is kept in `AppSettings.dryAlerted`. The
    /// earlier version looked for the alert among *pending* requests, but these are
    /// delivered immediately and are never pending, so every refresh alerted again.
    static func notifyDryPlants(_ sensors: [MoistureSensor]) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        // Without permission nothing would be shown; don't mark plants as alerted, or
        // they would stay silent after the user later allows notifications.
        guard status == .authorized || status == .provisional else { return }

        var alerted = AppSettings.dryAlerted
        for sensor in sensors {
            // A missing or stale reading says nothing about the soil right now.
            guard let value = sensor.value, !sensor.isStale else { continue }
            let id = "dry-\(sensor.id)"
            let minimum = AppSettings.dryMinimum(for: sensor.id)

            switch dryAlertAction(value: value, minimum: minimum,
                                  alreadyAlerted: alerted.contains(sensor.id)) {
            case .alert:
                let content = UNMutableNotificationContent()
                content.title = "🌱 \(sensor.name) is dry"
                content.body = "Moisture is \(Int(value.rounded()))%, below its \(Int(minimum.rounded()))% minimum. Time to water."
                content.sound = .default
                do {
                    try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                    alerted.insert(sensor.id)
                } catch {
                    // Not recorded as alerted, so the next refresh tries again.
                }
            case .rearm:
                alerted.remove(sensor.id)
                center.removeDeliveredNotifications(withIdentifiers: [id])
            case .nothing:
                break
            }
        }
        AppSettings.dryAlerted = alerted
    }

    // MARK: - Watering reminders

    /// Hour of the day (local time) a watering reminder is delivered.
    static let reminderHour = 9

    /// The moment a reminder is due: `intervalDays` after the last watering, at
    /// `reminderHour`. Nil when reminders are off or nothing has been logged yet.
    static func wateringReminderDate(lastWatered: Date?, intervalDays: Int,
                                     calendar: Calendar = .current) -> Date? {
        guard intervalDays > 0, let lastWatered,
              let dueDay = calendar.date(byAdding: .day, value: intervalDays, to: lastWatered)
        else { return nil }
        return calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: dueDay)
    }

    /// Queues this plant's next watering reminder, replacing any earlier one, or
    /// cancels it when the interval is 0 or the due time has already passed.
    static func updateWateringReminder(plantName: String, entityId: String,
                                       lastWatered: Date?, intervalDays: Int) {
        guard let fireDate = wateringReminderDate(lastWatered: lastWatered, intervalDays: intervalDays) else {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: ["water-\(entityId)"])
            return
        }
        scheduleWateringReminder(plantName: plantName, entityId: entityId,
                                 fireDate: fireDate, intervalDays: intervalDays)
    }

    /// Schedules a single watering reminder at `fireDate`.
    static func scheduleWateringReminder(plantName: String, entityId: String,
                                         fireDate: Date, intervalDays: Int) {
        let center = UNUserNotificationCenter.current()
        let id = "water-\(entityId)"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard fireDate > .now else { return }

        let content = UNMutableNotificationContent()
        content.title = "💧 Time to water \(plantName)"
        content.body = "It has been \(intervalDays) days since the last logged watering."
        content.sound = .default

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

/// Lets alerts show while the app is open. Without a delegate iOS silently drops a
/// notification that fires while the app is in the foreground, and because a dry
/// plant only alerts once per dry spell, that one alert would be lost for good.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
