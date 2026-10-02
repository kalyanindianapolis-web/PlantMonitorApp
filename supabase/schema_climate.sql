-- Plant Monitor — climate (Nest thermostat) schema
-- Run in the Supabase SQL Editor AFTER schema.sql.
--
-- Shape note: plants store one value per row because there is one metric. A
-- thermostat has four (temperature, humidity, setpoint, hvac_action), so
-- climate_readings is long-format — one row per metric per tick — and the
-- latest_climate view pivots the newest of each back into a single row for the
-- dashboard. That keeps history queries uniform: every chart is
-- "give me one metric over time", whatever the metric.

-- ---------------------------------------------------------------- tables

create table if not exists thermostats (
    entity_id  text primary key,          -- 'climate.living_room'
    name       text not null,             -- 'Living Room'
    created_at timestamptz not null default now()
);

create table if not exists climate_readings (
    id          bigserial primary key,
    entity_id   text not null references thermostats (entity_id) on delete cascade,
    -- Mirrors ClimateMetric in ClimateReading.swift. The CHECK means a typo in the
    -- Home Assistant automation fails loudly at insert instead of silently
    -- creating a series the app will never look for.
    metric      text not null check (metric in ('temperature', 'humidity', 'setpoint', 'hvac_action')),
    -- hvac_action is stored numerically (-1 unknown, 0 off, 1 idle, 2 heating,
    -- 3 cooling) so it sorts and filters like any other metric.
    value       double precision not null,
    recorded_at timestamptz not null default now()
);

-- Serves both app queries: newest-per-metric, and a time-ranged scan of one metric.
create index if not exists climate_lookup
    on climate_readings (entity_id, metric, recorded_at desc);

-- ---------------------------------------------------------------- view

-- One row per thermostat with the newest value of each metric. Scalar subqueries
-- rather than a GROUP BY pivot: each one hits the index above directly, and a
-- metric that has never been reported simply comes back null instead of dropping
-- the whole thermostat from the result.
create or replace view latest_climate as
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
      where r.entity_id = t.entity_id) as recorded_at
from thermostats t;

-- ---------------------------------------------------------------- RLS

-- Same posture as the plant tables: the app ships only the anon key and gets
-- SELECT. Inserts come from Home Assistant with the service_role key.
alter table thermostats      enable row level security;
alter table climate_readings enable row level security;

drop policy if exists "anon reads thermostats"      on thermostats;
drop policy if exists "anon reads climate_readings" on climate_readings;

create policy "anon reads thermostats"      on thermostats      for select to anon using (true);
create policy "anon reads climate_readings" on climate_readings for select to anon using (true);

grant select on latest_climate to anon;

-- ---------------------------------------------------------------- thermostat

-- REPLACE the entity_id below with your real Nest entity from
-- Developer Tools > States (filter "climate."). The name is display-only and can
-- be changed with an UPDATE at any time.
insert into thermostats (entity_id, name) values
    ('climate.living_room', 'Living Room')
on conflict (entity_id) do nothing;
