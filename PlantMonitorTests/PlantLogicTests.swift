import XCTest
@testable import PlantMonitor

/// The rules the app's verdicts rest on: what counts as dry, when a reading is
/// stale, when an alert fires, how fast a plant is drying, and what the Today
/// banner and widgets say. None of these touch the network.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A synthetic history: `value(day)` sampled every `stepMin` minutes for `days`.
private func series(_ value: (Double) -> Double, days: Double, stepMin: Double = 5) -> [MoistureReading] {
    stride(from: 0.0, to: days * 1440, by: stepMin).map {
        MoistureReading(date: t0.addingTimeInterval($0 * 60), value: value($0 / 1440))
    }
}

final class MoistureBandTests: XCTestCase {
    private func band(_ value: Double?, _ lo: Double, _ hi: Double) -> MoistureBand {
        MoistureBand(value: value, idealMin: lo, idealMax: hi)
    }

    func testBandFollowsThePlantsOwnRange() {
        XCTAssertEqual(band(22, 15, 40), .moist, "22% is fine for a plant that likes 15-40%")
        XCTAssertEqual(band(34, 40, 70), .dry, "34% is dry for a plant that likes 40-70%")
        XCTAssertEqual(band(42, 40, 70), .drying)
        XCTAssertEqual(band(55, 40, 70), .moist)
        XCTAssertEqual(band(80, 40, 70), .wet)
        XCTAssertEqual(band(nil, 40, 70), .unknown)
    }

    func testTheMinimumItselfIsNotDry() {
        XCTAssertNotEqual(band(40, 40, 70), .dry)
        XCTAssertEqual(band(39.9, 40, 70), .dry)
    }

    func testNarrowRangeKeepsAnInRangeZone() {
        XCTAssertEqual(band(31, 30, 34), .drying)
        XCTAssertEqual(band(33, 30, 34), .moist)
    }
}

final class StalenessTests: XCTestCase {
    private func sensor(_ value: Double?, ageMinutes: Double) -> MoistureSensor {
        MoistureSensor(row: LatestReading(entityId: "sensor.x_moisture", name: "X", value: value,
                                          recordedAt: Date().addingTimeInterval(-ageMinutes * 60)))
    }

    func testRecentReadingIsLive() {
        let live = sensor(50, ageMinutes: 5)
        XCTAssertFalse(live.isStale)
        XCTAssertEqual(live.band(), .moist)
    }

    func testOldReadingIsShownAsOffline() {
        let stale = sensor(50, ageMinutes: 45)
        XCTAssertTrue(stale.isStale)
        XCTAssertEqual(stale.band(), .unknown, "a dead sensor must not keep a healthy colour")
    }
}

final class DryAlertTests: XCTestCase {
    func testOneAlertPerDrySpell() {
        var alerted = false
        var log: [String] = []
        for value in [45.0, 31, 29, 28, 20, 29.5, 31, 32, 34, 29, 28] {
            switch NotificationManager.dryAlertAction(value: value, minimum: 30, alreadyAlerted: alerted) {
            case .alert: alerted = true; log.append("alert@\(value)")
            case .rearm: alerted = false; log.append("rearm@\(value)")
            case .nothing: break
            }
        }
        // Alerts on the way down, stays quiet while dry and while hovering just
        // above the line, re-arms only once 3 points clear, then alerts again.
        XCTAssertEqual(log, ["alert@29.0", "rearm@34.0", "alert@29.0"])
    }
}

final class WateringReminderTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    private var watered: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 3, minute: 15))!
    }

    func testReminderLandsAtNineOnTheDueDay() {
        let due = NotificationManager.wateringReminderDate(lastWatered: watered, intervalDays: 7, calendar: calendar)
        XCTAssertEqual(due, calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 9)))
    }

    func testNoReminderWhenOffOrNeverWatered() {
        XCTAssertNil(NotificationManager.wateringReminderDate(lastWatered: watered, intervalDays: 0, calendar: calendar))
        XCTAssertNil(NotificationManager.wateringReminderDate(lastWatered: nil, intervalDays: 7, calendar: calendar))
    }
}

final class DownsampleTests: XCTestCase {
    private let month = (0..<8637).map { (t0.addingTimeInterval(Double($0) * 300), Double($0 % 100)) }

    func testThirtyDaysThinToAChartableSize() {
        let thin = Downsample.buckets(month, maxPoints: 300)
        XCTAssertLessThanOrEqual(thin.count, 300)
        XCTAssertGreaterThanOrEqual(thin.count, 250)
        XCTAssertEqual(thin.last?.0, month.last?.0, "the line must end on the newest real sample")
        XCTAssertEqual(thin.last?.1, month.last?.1)
        XCTAssertTrue(zip(thin, thin.dropFirst()).allSatisfy { $0.0 < $1.0 }, "points stay in time order")
    }

    func testShortSeriesIsLeftAlone() {
        XCTAssertEqual(Downsample.buckets(Array(month.prefix(288)), maxPoints: 300).count, 288)
        XCTAssertTrue(Downsample.buckets([], maxPoints: 300).isEmpty)
    }

    func testAveragingKeepsAConstantLevel() {
        let flat = Downsample.buckets((0..<900).map { (t0.addingTimeInterval(Double($0)), 42.0) }, maxPoints: 300)
        XCTAssertTrue(flat.allSatisfy { abs($0.1 - 42) < 1e-9 })
    }
}

final class DryingForecastTests: XCTestCase {
    func testSteadyDryDown() throws {
        let forecast = try XCTUnwrap(DryingForecast(readings: series({ 70 - 4 * $0 }, days: 7)))
        XCTAssertEqual(forecast.lossPerDay, 4, accuracy: 0.01)
        XCTAssertEqual(forecast.daysLeft(current: 42, minimum: 30), 3, accuracy: 0.01)
        XCTAssertEqual(forecast.daysLeft(current: 25, minimum: 30), 0, "already below the minimum")
    }

    func testOnlyTheSettledSlopeAfterAWateringCounts() throws {
        // 6 points/day before a watering on day 4, a fast 6-hour drain, then 3/day.
        let readings = series({ day in
            day < 4 ? 60 - 6 * day : (day < 4.25 ? 80 - 40 * (day - 4) : 70 - 3 * (day - 4.25))
        }, days: 7)
        let forecast = try XCTUnwrap(DryingForecast(readings: readings))
        XCTAssertEqual(forecast.lossPerDay, 3, accuracy: 0.05)
    }

    func testNoForecastWithoutAMeasurableDryDown() {
        XCTAssertNil(DryingForecast(readings: series({ day in day < 6.875 ? 60 - 4 * day : 80 - 10 * (day - 6.875) }, days: 7)),
                     "watered 3 hours ago")
        XCTAssertNil(DryingForecast(readings: series({ _ in 50 }, days: 7)), "flat")
        XCTAssertNil(DryingForecast(readings: series({ 40 + $0 }, days: 7)), "rising")
        XCTAssertNil(DryingForecast(readings: []), "no data")
    }

    func testRateIsTheSameForAWeekOrAMonthOfHistory() throws {
        // A curved dry-down: fast at first, slower later.
        let curve: (Double) -> Double = { 80 * exp(-$0 / 8) + 5 }
        let week = try XCTUnwrap(DryingForecast(readings: series({ curve($0 + 23) }, days: 7)))
        let month = try XCTUnwrap(DryingForecast(readings: series(curve, days: 30)))
        XCTAssertEqual(week.lossPerDay, month.lossPerDay, accuracy: 0.05)
    }

    func testWording() {
        XCTAssertEqual(DryingForecast.waterLeftText(days: 9.2), "about 9 days of water left")
        XCTAssertEqual(DryingForecast.waterLeftText(days: 0.4), "less than a day of water left")
        XCTAssertEqual(WaterLeft.short(days: 12.4), "12 days")
    }
}

final class PlantSummaryTests: XCTestCase {
    private let now = Date()

    private func plant(_ name: String, _ value: Double?, _ lo: Double, _ hi: Double,
                       loss: Double? = nil, ageMinutes: Double = 2) -> PlantSnapshot {
        PlantSnapshot(id: name, name: name, value: value,
                      recordedAt: now.addingTimeInterval(-ageMinutes * 60),
                      idealMin: lo, idealMax: hi, lossPerDay: loss)
    }

    func testOneDryPlantLeads() {
        let summary = PlantSummary(plants: [plant("ZZ", 48, 20, 50, loss: 2),
                                            plant("Ivy", 34, 40, 70, loss: 4),
                                            plant("Snake", 22, 15, 40, loss: 1.4)], at: now)
        XCTAssertEqual(summary.kind, .needsWater)
        XCTAssertEqual(summary.title, "Ivy needs water")
        XCTAssertEqual(summary.detail, "34%, below its 40–70% range")
        XCTAssertEqual(summary.focus?.id, "Ivy")
        // After the dry plant, fewest days of water left first: Snake has 5, ZZ has 14.
        XCTAssertEqual(summary.ordered.map(\.id), ["Ivy", "Snake", "ZZ"])
    }

    func testSeveralDryPlantsFurthestBelowFirst() {
        let summary = PlantSummary(plants: [plant("Ivy", 34, 40, 70), plant("Palm", 5, 30, 60),
                                            plant("ZZ", 48, 20, 50)], at: now)
        XCTAssertEqual(summary.title, "2 plants need water")
        XCTAssertEqual(summary.detail, "Palm, Ivy")
    }

    func testAllGoodNamesTheNextPlantDue() {
        let summary = PlantSummary(plants: [plant("ZZ", 48, 20, 50, loss: 2),
                                            plant("Snake", 22, 15, 40, loss: 1.4)], at: now)
        XCTAssertEqual(summary.kind, .allGood)
        XCTAssertEqual(summary.focus?.id, "Snake")
        XCTAssertEqual(summary.detail, "Next up: Snake, about 5 days of water left.")
    }

    func testStaleSensorsAreNotVouchedFor() {
        let stale = [plant("Snake", 22, 15, 40, ageMinutes: 50), plant("ZZ", 48, 20, 50, ageMinutes: 50)]
        XCTAssertEqual(PlantSummary(plants: stale, at: now).kind, .noReadings,
                       "the app stops trusting a reading after 30 minutes")
        XCTAssertEqual(PlantSummary(plants: stale, at: now, staleAfter: PlantSnapshot.widgetStaleAfter).kind, .allGood,
                       "widgets refresh less often, so they allow 2 hours")
    }

    func testNoPlants() {
        XCTAssertEqual(PlantSummary(plants: [], at: now).kind, .noPlants)
    }
}
