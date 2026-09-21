-- Plant Monitor — Supabase schema
-- Run this once in the Supabase SQL Editor (Dashboard → SQL Editor → New query).
--
-- Design note: `readings` is denormalized on entity_id rather than joining a UUID
-- primary key. That keeps the Home Assistant rest_command payload a flat one-liner,
-- and it keeps the same `sensor.snake_plant_moisture` strings the iPhone app already
-- uses as the key for its local SwiftData care profiles — so no data migration.

-- ---------------------------------------------------------------- tables

create table if not exists plants (
    entity_id  text primary key,          -- 'sensor.snake_plant_moisture'
    name       text not null,             -- 'Snake Plant'
    created_at timestamptz not null default now()
);

create table if not exists readings (
    id          bigserial primary key,
    entity_id   text not null references plants (entity_id) on delete cascade,
    value       double precision not null,
    recorded_at timestamptz not null default now()
);

-- Serves both app queries: newest-per-plant, and a time-ranged history scan.
create index if not exists readings_lookup on readings (entity_id, recorded_at desc);

-- ---------------------------------------------------------------- view

-- One row per plant with its most recent reading; backs the dashboard grid.
-- LEFT JOIN so a plant with no readings yet still appears (value comes back null,
-- which the app renders as the gray "Offline" band).
create or replace view latest_readings as
select distinct on (p.entity_id)
       p.entity_id,
       p.name,
       r.value,
       r.recorded_at
from plants p
left join readings r using (entity_id)
order by p.entity_id, r.recorded_at desc;

-- ---------------------------------------------------------------- RLS

-- The app ships only the anon key, so anon gets SELECT and nothing else.
-- Inserts come from Home Assistant using the service_role key, which bypasses RLS
-- and must never be compiled into the app.
alter table plants   enable row level security;
alter table readings enable row level security;

drop policy if exists "anon reads plants"   on plants;
drop policy if exists "anon reads readings" on readings;

create policy "anon reads plants"   on plants   for select to anon using (true);
create policy "anon reads readings" on readings for select to anon using (true);

-- Views run with the privileges of their owner; make sure anon can read this one.
grant select on latest_readings to anon;

-- ---------------------------------------------------------------- plants

-- Names mirror the ESPHome `name:` values in plant-monitor-living-room.yaml.
-- Only the three calibrated sensors are listed. Sensors 4-6 (Ponytail Palm,
-- Plant 5, Plant 6) exist in the ESPHome config but are uncalibrated placeholders,
-- so they are deliberately left out until real probes are fitted and calibrated.
insert into plants (entity_id, name) values
    ('sensor.snake_plant_moisture',   'Snake Plant'),
    ('sensor.zz_plant_moisture',      'ZZ Plant'),
    ('sensor.devils_ivy_moisture',    'Devils Ivy')
on conflict (entity_id) do nothing;
