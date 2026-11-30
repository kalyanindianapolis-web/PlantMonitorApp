# Plant Monitor — iPhone App

A native SwiftUI app that reads your 4-plant soil-moisture system from a **Supabase**
Postgres database. Live gauges, history charts, watering log, per-plant care profiles,
and best-effort dry-alert notifications — **from anywhere**, not just home Wi-Fi.

Pairs with the ESP32 + ESPHome build in `../Soil Moisture/`.

---

## How the data flows

```
ESP32 (ESPHome)  ──native API──>  Home Assistant on the Pi
                                         │
                                         │  rest_command, every 5 min
                                         ▼
                                    Supabase (Postgres)
                                         │
                                         │  PostgREST over HTTPS
                                         ▼
                                  This app (anywhere)
```

Home Assistant is still the hub — it talks to the ESP32 and drives the LEDs. It just
also pushes each reading to Supabase, which is what makes the app work off the home
network. Previously the app hit HA's REST API directly at `homeassistant.local`, an
mDNS name that only resolves on the LAN, so it was useless away from the house.

## What's in here

```
PlantMonitor/
  App/            PlantMonitorApp.swift (@main), AppState.swift (+ AppSettings)
  Networking/     SupabaseClient.swift, SupabaseRow.swift, KeychainStore.swift
  Models/         MoistureSensor.swift, PlantProfile.swift, WateringEvent.swift  (SwiftData)
  Views/          DashboardView, PlantDetailView, PlantEditView, SettingsView, MoistureGauge
  Charts/         MoistureChart.swift  (Swift Charts)
  Notifications/  NotificationManager.swift, BackgroundRefresh.swift
  Info.plist      Background-task keys
supabase/
  schema.sql      Tables, the latest_readings view, RLS policies, the 4 plants
  seed_demo.sql   7 days of synthetic readings, so you can test with no hardware
homeassistant/
  rest_command.yaml              Paste into configuration.yaml
  automation_supabase_push.yaml  Paste into automations.yaml
```

Also in the repo:

```
Shared/               Code used by both the app and the widgets: MoistureBand,
                      PlantSnapshot / PlantSummary (the one place a plant's verdict
                      is decided), SharedStore (App Group storage)
PlantMonitorWidgets/  The "Plants Today" widget: small and medium Home Screen sizes,
                      and three Lock Screen sizes
Config/               Entitlements for both targets and the widget's Info.plist
PlantMonitorTests/    Unit tests for the rules the verdicts rest on (no network)
```

Run the tests from Xcode with Cmd-U, or from the command line (boot the simulator
first, or the first launch can fail with "Application failed preflight checks"):

```bash
xcodebuild test -project PlantMonitor.xcodeproj -scheme PlantMonitor \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

The app and the widget share the App Group `group.com.kalyanhari.plantmonitor`. The
build number is `CURRENT_PROJECT_VERSION` at the project level, so both targets
always carry the same one. The Climate tab stays hidden until a thermostat reports.

No third-party Swift packages — the Supabase client is plain `URLSession` against
PostgREST, matching the rest of the codebase.

---

## Setup

### 1. Supabase

1. Create a project at [supabase.com](https://supabase.com) (the free tier is plenty).
2. SQL Editor → New query → paste **`supabase/schema.sql`** → Run. This creates the
   tables, the `latest_readings` view, row-level security, and your four plants.
3. Project Settings → API → copy the **Project URL** and the **anon (public)** key.

> **Key hygiene.** The app gets only the *anon* key, which RLS restricts to `SELECT`.
> The *service_role* key bypasses RLS and belongs solely on the Pi — never in the app.

### 2. Home Assistant (on the Pi)

1. Add the contents of `homeassistant/rest_command.yaml` to `configuration.yaml`, and
   put the service_role key in `secrets.yaml` as described in that file.
2. Add `homeassistant/automation_supabase_push.yaml` to `automations.yaml`.
3. Restart HA. Verify with Developer Tools → Actions → run
   `rest_command.supabase_push_reading` once; then check `select * from readings
   order by recorded_at desc limit 10;` in Supabase.

It pushes every 5 minutes rather than on every state change: the ESP32 samples every
60 s, which would be ~3.2M rows/year and crowd the free tier. Every 5 minutes is
~1,728 rows/day and still finer than the app's own refresh.

### 3. The app

Open `PlantMonitor.xcodeproj`, then under **Signing & Capabilities** set a team — add
your Apple ID under Xcode → Settings → Accounts if you haven't; a free account is fine.

> **This step is required, not optional.** The anon key is stored in the Keychain, and
> iOS Keychain writes need the `application-identifier` entitlement, which Xcode only
> injects once a team is selected. Without it `SecItemAdd` fails with OSStatus **-34018**
> (`errSecMissingEntitlement`) and the app reports "Couldn't save the key to the Keychain".
> Command-line builds using `CODE_SIGNING_ALLOWED=NO` hit exactly this.

Then run. On first launch: **Open Settings** → paste the project URL and anon key →
**Save & Test Connection**.

Approve the Notifications prompt when iOS shows it. There is no Local Network prompt
any more — Supabase is ordinary HTTPS.

---

## Testing without the hardware

Because Supabase is reachable from anywhere, you can exercise the whole app with no
Pi and no ESP32 running — including in the Simulator:

1. Run `supabase/seed_demo.sql` in the SQL Editor. It writes 7 days of 15-minute
   samples per plant, shaped as watering spikes followed by a slow dry-down.
2. Launch the app and point it at the project. You should get four gauges in mixed
   red/yellow/green bands, populated history charts, and several auto-detected
   waterings in each plant's log.

Re-running the seed is safe; it clears `readings` first.

---

## Building from the command line

Two quirks of this project, both worth knowing before you fight them:

- **There is no shared scheme**, so `xcodebuild -scheme` fails with *"Supported
  platforms for the buildables in the current scheme is empty."* Build the target
  directly with `-target` instead.
- **`actool` fails** if your installed simulator runtime is older than the iOS SDK
  (`No simulator runtime version from [...] available to use with iphonesimulator SDK
  version ...`). The asset catalog only holds placeholder icons, so excluding it is
  harmless. The real fix is `xcodebuild -downloadPlatform iOS` to get a matching
  runtime (~8 GB).

```bash
xcodebuild -project PlantMonitor.xcodeproj -target PlantMonitor \
  -configuration Debug -sdk iphonesimulator -arch arm64 \
  CODE_SIGNING_ALLOWED=NO EXCLUDED_SOURCE_FILE_NAMES="*.xcassets" build
```

If `xcodebuild` can't load `IDESimulatorFoundation` at all, run
`xcodebuild -runFirstLaunch` to refresh Xcode's system frameworks.

---

## Notes & limitations

- **Remote access:** works anywhere, which was the point. The app never touches your
  LAN, so nothing needs to be exposed to the internet — HA stays firewalled and only
  makes outbound requests.
- **LED control was removed** from the app: Supabase is a database and can't reach the
  ESP32. The physical LEDs are unaffected — they're driven by HA automations on the Pi.
- **Notifications are best-effort.** Scheduled on-device via Background App Refresh,
  which iOS throttles (can be hours apart; won't run if you force-quit the app). They
  do now fire off-network, since the data source is reachable from anywhere. For
  guaranteed dry-alerts, keep the **HA Companion app** installed.
- **Care profiles are local.** Photos, species notes, and the watering log live in
  SwiftData on the device, keyed by `entity_id`. They aren't synced to Supabase, and
  they survived the migration from Home Assistant because the keys didn't change.
- **History depth** is limited only by what Supabase has collected since you installed
  the automation — it can't backfill HA's recorder, which keeps ~10 days by default.

## Map to your hardware

| ESPHome `name:` | Supabase `entity_id` | Shown as |
|-----------------|----------------------|----------|
| Snake Plant Moisture | `sensor.snake_plant_moisture` | Snake Plant |
| ZZ Plant Moisture | `sensor.zz_plant_moisture` | ZZ Plant |
| Devils Ivy Moisture | `sensor.devils_ivy_moisture` | Devils Ivy |
| Ponytail Palm Moisture | `sensor.ponytail_palm_moisture` | Ponytail Palm |

Display names now come from the `plants` table, so renaming a plant is an `UPDATE` —
no app change and no ESPHome reflash.

Plant 4 (Ponytail Palm, GPIO33) was calibrated on 2026-10-13 (2.694 V dry, 1.143 V
wet) from the "Ponytail Palm Probe Voltage" diagnostic sensor.

Check real HA entity ids under Developer Tools → States before editing the push
automation. Home Assistant named plant 4's entity with the area prefix
(`sensor.living_room_plant_monitor_living_room_ponytail_palm_moisture`), unlike
plants 1-3, and a wrong id is skipped silently.
