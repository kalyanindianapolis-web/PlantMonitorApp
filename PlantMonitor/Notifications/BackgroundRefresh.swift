import Foundation
import BackgroundTasks

/// Periodic background fetch of moisture states to drive local dry-alerts.
///
/// NOTE: iOS decides when (and whether) to run these — intervals can be hours
/// apart and won't run if the app is force-quit. This is best-effort; the HA
/// Companion app remains the reliable alerting path (see README).
enum BackgroundRefresh {
    static let taskIdentifier = "com.plantmonitor.refresh"

    static func register() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier, using: nil
        ) { task in
            handle(task as! BGAppRefreshTask)
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)  // ~30 min
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()  // always queue the next one

        let work = Task {
            let client = HomeAssistantClient()
            let threshold = UserDefaults.standard.double(forKey: "ha.dryThreshold")
            do {
                let sensors = try await client.fetchMoistureSensors()
                await NotificationManager.notifyDryPlants(
                    sensors, threshold: threshold == 0 ? 25 : threshold)
                task.setTaskCompleted(success: true)
            } catch {
                task.setTaskCompleted(success: false)
            }
        }

        task.expirationHandler = { work.cancel() }
    }
}
