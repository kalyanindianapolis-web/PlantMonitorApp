# Plant Monitor — iPhone App

A native SwiftUI app that reads your 6-plant soil-moisture system from **Home Assistant**
over your home Wi-Fi. Live gauges, history charts, watering log, per-plant care profiles,
and best-effort dry-alert notifications.

Built to pair with the ESP32 + ESPHome build in `../Soil Moisture/`.

---

## What's in here

```
PlantMonitor/
  App/            PlantMonitorApp.swift (@main), AppState.swift
  Networking/     HomeAssistantClient.swift, HAEntity.swift, KeychainStore.swift
  Models/         MoistureSensor.swift, PlantProfile.swift, WateringEvent.swift  (SwiftData)
  Views/          DashboardView, PlantDetailView, PlantEditView, SettingsView, MoistureGauge
  Charts/         MoistureChart.swift  (Swift Charts)
  Notifications/  NotificationManager.swift, BackgroundRefresh.swift
  Info.plist      LAN + ATS + background-task keys
```

> These are loose source files. Any "cannot find type in scope" errors you see in an editor
> are only because they aren't in an Xcode target yet — they resolve once you do the setup
> below.

---

## Setup (≈5 min)

1. **Xcode** → File → New → Project → **App**.
   - Product Name: `PlantMonitor`
   - Interface: **SwiftUI**, Language: **Swift**
   - Storage: **SwiftData** (or None — we configure the container in code)
   - Minimum Deployment: **iOS 17.0**
2. Delete the auto-generated `ContentView.swift` and the template `App` file.
3. Drag the `PlantMonitor/` subfolders into the project navigator ("Create groups", add to target).
4. **Info.plist keys** — either drop in the provided `Info.plist`, or add these to your target's
   Info settings:
   - `NSLocalNetworkUsageDescription` (string)
   - `NSBonjourServices` → `_home-assistant._tcp`, `_esphomelib._tcp`
   - `NSAppTransportSecurity` → `NSAllowsLocalNetworking = YES`
   - `BGTaskSchedulerPermittedIdentifiers` → `com.plantmonitor.refresh`
   - `UIBackgroundModes` → `fetch`, `processing`
5. **Signing & Capabilities** → select your Apple ID team (free is fine), add the
   **Background Modes** capability (check *Background fetch* + *Background processing*).
6. Build & run on your iPhone (must be on the same Wi-Fi as the Pi).

---

## First launch

1. The app opens on an empty dashboard → tap **Open Settings**.
2. Enter your HA URL (`http://homeassistant.local:8123` or the Pi's IP) and a
   **long-lived access token** (HA → profile → Security → Long-Lived Access Tokens → Create).
3. Tap **Save & Test Connection**. On success the 6 plants appear.
4. Approve the **Local Network** and **Notifications** prompts when iOS shows them.

The app auto-discovers every entity ending in `_moisture`, so renaming plants in ESPHome just
works — no code change. Tap a plant for history, care profile, watering log, and LED control.

---

## Notes & limitations

- **Connection scope:** home Wi-Fi only (by design). For remote access you'd add Nabu Casa
  Cloud or a VPN and let the app try a second URL.
- **Notifications are best-effort.** They are scheduled on-device via Background App Refresh,
  which iOS throttles (can be hours apart; won't run if you force-quit the app). For guaranteed
  dry-alerts, keep the **HA Companion app** installed — your build plan already configures a
  reliable HA automation there. True custom push would require APNs + a server (out of scope).
- **Token security:** stored only in the device Keychain, never hardcoded or synced.
- **LED control** calls `light.turn_on` on `light.plant_leds` — handy to flash and locate a plant.

---

## Map to your hardware

| ESPHome `name:` | HA entity_id (auto) | Shown as |
|-----------------|---------------------|----------|
| Snake Plant Moisture | `sensor.snake_plant_moisture` | Snake Plant |
| ZZ Plant Moisture | `sensor.zz_plant_moisture` | ZZ Plant |
| Devils Ivy Moisture | `sensor.devils_ivy_moisture` | Devils Ivy |
| Ponytail Palm Moisture | `sensor.ponytail_palm_moisture` | Ponytail Palm |
| Plant 5 Moisture | `sensor.plant_5_moisture` | Plant 5 |
| Plant 6 Moisture | `sensor.plant_6_moisture` | Plant 6 |
| Plant LEDs | `light.plant_leds` | LED control |

Tip: name plants 5 & 6 and finish calibrating sensors 4–6 in
`../Soil Moisture/plant-monitor-living-room.yaml` so their gauges read accurately.
