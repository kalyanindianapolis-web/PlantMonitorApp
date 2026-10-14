-- Plant Monitor — synthetic demo data
--
-- Lets you run and test the iPhone app before the Home Assistant automation is
-- installed, and without the Pi or the ESP32 running at all. Run in the Supabase
-- SQL Editor AFTER schema.sql. Safe to re-run: it clears readings first.
--
-- Produces 7 days of 15-minute samples per plant (672 points each, ~4k rows) as a
-- sawtooth: a fast rise when the plant is "watered", then a slow linear dry-down.
-- The rise is far larger than WateringDetector's 40-percentage-point threshold, so
-- the app should auto-detect and log several waterings per plant.

delete from readings;

insert into readings (entity_id, value, recorded_at)
select
    p.entity_id,
    -- 95% right after a watering, decaying `decay` points per hour, clamped to a
    -- believable range, plus a little sensor noise so the charts aren't perfectly
    -- straight lines.
    least(99, greatest(5,
        95 - p.decay * mod(
            (extract(epoch from (t - (now() - interval '7 days'))) / 3600.0 + p.phase_h)::numeric,
            p.period_h
        ) + (random() - 0.5) * 1.5
    ))::double precision,
    t
from (values
    -- entity_id,                      decay/hr, watering period (h), phase offset
    ('sensor.snake_plant_moisture',       1.05::numeric,  72::numeric,  6::numeric),
    ('sensor.zz_plant_moisture',          0.80::numeric,  96::numeric, 30::numeric),
    ('sensor.devils_ivy_moisture',        1.60::numeric,  48::numeric, 12::numeric),
    ('sensor.ponytail_palm_moisture',     0.60::numeric, 120::numeric, 50::numeric)
) as p (entity_id, decay, period_h, phase_h)
cross join generate_series(
    now() - interval '7 days',
    now(),
    interval '15 minutes'
) as t;

-- Sanity check: row count, and the current value/band per plant.
select entity_id,
       name,
       round(value::numeric, 1) as latest_value,
       case when value < 30 then 'dry (red)'
            when value < 60 then 'drying (yellow)'
            else 'moist (green)' end as band,
       recorded_at
from latest_readings
order by entity_id;
