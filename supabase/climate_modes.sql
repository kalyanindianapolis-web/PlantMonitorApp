-- Plant Monitor — climate HVAC mode + preset mode migration
--
-- Canonical run order, start to finish:
--   1. schema.sql           plants + readings
--   2. schema_climate.sql   thermostats + climate_readings + latest_climate
--   3. climate_modes.sql    THIS FILE — adds hvac_mode + preset_mode
--   4. commands.sql         control channel (then its own dashboard setup steps)
--
-- Do NOT run climate_schema.sql; it is a superseded duplicate of step 2 and
-- says so in its own header.
--
-- Why: ThermostatSnapshot only carried hvac_action (what the unit is DOING), not
-- what it is SET TO. The app's HVAC mode picker had to guess the mode from
-- hvac_action, and the eco toggle always started false — both lie whenever the
-- thermostat was last changed from the Nest app rather than this app. This
-- migration widens climate_readings to also accept 'hvac_mode' and 'preset_mode'
-- as metrics, and widens latest_climate to surface their newest values.
--
-- Additive and idempotent — safe to re-run.

-- ---------------------------------------------------------------- metric check

-- The original CHECK constraint is column-inline in both base schema files, so
-- Postgres auto-named it climate_readings_metric_check. A column-inline CHECK
-- can't be altered in place, so drop and recreate it widened.
alter table climate_readings drop constraint if exists climate_readings_metric_check;

alter table climate_readings add constraint climate_readings_metric_check
    check (metric in ('temperature', 'humidity', 'setpoint', 'hvac_action', 'hvac_mode', 'preset_mode'));

-- ---------------------------------------------------------------- view

-- Dropped and rebuilt rather than CREATE OR REPLACE'd, deliberately.
--
-- REPLACE requires every existing column to keep not just its name and position but
-- its TYPE, and two different base schemas were committed to this repo:
-- schema_climate.sql casts hvac_action to ::int, while climate_schema.sql left it
-- double precision. Whichever one was actually applied to the live project, a REPLACE
-- would fail against the other with "cannot change data type of view column". A drop
-- sidesteps that and makes this migration safe to run either way.
--
-- Nothing depends on the view except the app's own SELECTs, so dropping it is cheap —
-- but it does discard the grant, which is re-issued at the bottom of this file.
drop view if exists latest_climate;

-- The existing seven columns (entity_id, name, temperature_c, humidity, setpoint_c,
-- hvac_action, recorded_at) keep their exact names and order so the app's existing
-- decoding is unaffected; hvac_mode and preset_mode are appended last.
create view latest_climate as
select
    t.entity_id,
    t.name,
    (select r.value from climate_readings r
      where r.entity_id = t.entity_id and r.metric = 'temperature'
      order by r.recorded_at desc limit 1) as temperature_c,
    (select r.value from climate_readings r
      where r.entity_id = t.entity_id and r.metric = 'humidity'
      order by r.recorded_at desc limit 1) as humidity,
    (select r.value from climate_readings r
      where r.entity_id = t.entity_id and r.metric = 'setpoint'
      order by r.recorded_at desc limit 1) as setpoint_c,
    -- The app decodes this as Int, so cast away the double.
    (select r.value::int from climate_readings r
      where r.entity_id = t.entity_id and r.metric = 'hvac_action'
      order by r.recorded_at desc limit 1) as hvac_action,
    (select max(r.recorded_at) from climate_readings r
      where r.entity_id = t.entity_id) as recorded_at,
    -- What the thermostat is SET TO, not what it's doing — off=0, heat=1, cool=2,
    -- heat_cool=3, unknown=-1.
    (select r.value::int from climate_readings r
      where r.entity_id = t.entity_id and r.metric = 'hvac_mode'
      order by r.recorded_at desc limit 1) as hvac_mode,
    -- none=0, eco=1, unknown=-1.
    (select r.value::int from climate_readings r
      where r.entity_id = t.entity_id and r.metric = 'preset_mode'
      order by r.recorded_at desc limit 1) as preset_mode
from thermostats t;

-- Re-grant, REQUIRED. A grant is attached to the view object, so dropping the view
-- above dropped the base schema's `grant select on latest_climate to anon` with it.
-- (It would have survived a CREATE OR REPLACE, which keeps the same OID — but this
-- migration deliberately drops instead, for the type-compatibility reason explained
-- at the top.) Without this line every anonymous read fails with "permission denied
-- for view latest_climate", which in the app surfaces as the Climate tab going empty
-- with an unauthorized error — on a fresh install with no setup to blame it on.
grant select on latest_climate to anon;
