-- ###########################################################################
-- ##  SUPERSEDED — DO NOT RUN THIS FILE.  Use supabase/schema_climate.sql.  ##
-- ###########################################################################
--
-- Two climate schemas ended up committed to this repo. They create the same
-- thermostats/climate_readings tables, but build `latest_climate` differently,
-- and schema_climate.sql is the better one on both counts:
--   * scalar subqueries that hit the (entity_id, metric, recorded_at desc)
--     index directly, instead of this file's CTE-and-pivot;
--   * value::int on hvac_action, which this file leaves as double precision
--     while the app decodes that column as Int.
--
-- Confirmed as of 2026-10-13: neither file had been applied to the live
-- Supabase project yet, so there is nothing to migrate off — just run the
-- other one.
--
-- Canonical order:
--   schema.sql -> schema_climate.sql -> climate_modes.sql -> commands.sql
--
-- Kept only so the history of this decision is legible; safe to delete.
--
-- ---------------------------------------------------------------------------
-- Original header follows.
--
-- Plant Monitor — Climate (Nest thermostat) schema
-- Run this once in the Supabase SQL Editor (Dashboard → SQL Editor → New query),
-- after schema.sql. This is additive: it lives alongside `plants`/`readings` and
-- does not touch those tables, the `latest_readings` view, or their policies.
--
-- Units: Home Assistant's Nest integration always reports temperature in Celsius,
-- regardless of HA's display-unit setting (it's hardcoded in the integration).
-- So Celsius is the storage format here too — `temperature_c` / `setpoint_c` — and
-- any Fahrenheit conversion happens only in the app at render time. Humidity is a
-- plain 0-100 percent. hvac_action is stored as the numeric encoding documented
-- below rather than the HA string, so the app doesn't need to parse text.

-- ---------------------------------------------------------------- tables

create table if not exists thermostats (
    entity_id  text primary key,          -- 'climate.living_room'
    name       text not null,             -- 'Living Room'
    created_at timestamptz not null default now()
);

-- One row per metric per sample rather than one wide row, so adding a metric later
-- (e.g. eco_mode) never means an ALTER TABLE. Mirrors the `readings` shape.
create table if not exists climate_readings (
    id          bigserial primary key,
    entity_id   text not null references thermostats (entity_id) on delete cascade,
    -- hvac_action encoding: off=0, idle=1, heating=2, cooling=3, unknown=-1.
    metric      text not null check (metric in ('temperature', 'humidity', 'setpoint', 'hvac_action')),
    value       double precision not null,
    recorded_at timestamptz not null default now()
);

-- Serves both app queries: newest-per-thermostat-per-metric, and a time-ranged
-- history scan for one metric.
create index if not exists climate_readings_lookup on climate_readings (entity_id, metric, recorded_at desc);

-- ---------------------------------------------------------------- view

-- One row per thermostat with its four most recent metrics pivoted to columns;
-- backs the dashboard's climate card. LEFT JOIN so a thermostat with no readings
-- yet still appears (metrics come back null, same "Offline" treatment as plants).
-- The CTE is load-bearing: it reduces the table to ONE row per (entity_id, metric)
-- — the newest — before anything is pivoted. Aggregating straight off
-- climate_readings instead would make `max(value) filter (where metric = ...)`
-- mean "the highest temperature ever recorded", not "the current temperature",
-- and the dashboard would silently pin itself to the hottest day of the year.
-- Inside the CTE each metric has exactly one row, so max() here is just "take
-- that row's value", not a real aggregation.
create or replace view latest_climate as
with latest as (
    select distinct on (entity_id, metric)
           entity_id, metric, value, recorded_at
    from climate_readings
    order by entity_id, metric, recorded_at desc
)
select
    t.entity_id,
    t.name,
    max(l.value) filter (where l.metric = 'temperature') as temperature_c,
    max(l.value) filter (where l.metric = 'humidity')    as humidity,
    max(l.value) filter (where l.metric = 'setpoint')    as setpoint_c,
    max(l.value) filter (where l.metric = 'hvac_action') as hvac_action,
    max(l.recorded_at)                                   as recorded_at
from thermostats t
left join latest l using (entity_id)
group by t.entity_id, t.name;

-- ---------------------------------------------------------------- RLS

-- Same posture as plants/readings: the app ships only the anon key, so anon gets
-- SELECT and nothing else. Inserts come from Home Assistant using the service_role
-- key, which bypasses RLS and must never be compiled into the app.
alter table thermostats      enable row level security;
alter table climate_readings enable row level security;

drop policy if exists "anon reads thermostats"      on thermostats;
drop policy if exists "anon reads climate_readings" on climate_readings;

create policy "anon reads thermostats"      on thermostats      for select to anon using (true);
create policy "anon reads climate_readings" on climate_readings for select to anon using (true);

-- Views run with the privileges of their owner; make sure anon can read this one.
grant select on latest_climate to anon;

-- ---------------------------------------------------------------- thermostats

-- Register your thermostat(s) here, one row per Nest. The entity_id must match
-- exactly what Home Assistant shows for it under Developer Tools -> States
-- (e.g. climate.living_room) — the rest_command foreign-keys on this column.
-- insert into thermostats (entity_id, name) values ('climate.living_room', 'Living Room');
