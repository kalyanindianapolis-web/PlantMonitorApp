-- Plant Monitor — commands (thermostat + pump control) schema
-- Run in the Supabase SQL Editor AFTER schema.sql and schema_climate.sql.
--
-- Why anon gets NO policy here, unlike every other table in this project:
-- commit 6bbe1c7 bundles the Supabase anon key into the app binary itself, so
-- every household member gets a zero-setup install with no sign-in required.
-- That's a deliberate tradeoff for READS — a fresh install must show plants
-- and thermostat readings with nobody signed in — but it also means anyone
-- who pulls the app apart can extract that same anon key. If anon could
-- INSERT into this table, that extracted key alone — no login, no
-- credentials — would let a stranger run the thermostat or the water pump.
-- So writes require a real signed-in `authenticated` user (Supabase Auth,
-- via the app's sign-in sheet), and anon gets nothing at all, not even
-- SELECT — commands are the app's own outgoing requests, it never needs to
-- read anyone else's.
--
-- Deliberately NOT climate-specific: this table is shared with the pump
-- "water_now" command from a parallel session — one table, one poller, one
-- ack path. entity_id is deliberately NOT a foreign key to thermostats,
-- because pump/switch entities must also be valid targets.

-- ---------------------------------------------------------------- table

create table if not exists commands (
    id           bigserial primary key,
    entity_id    text not null,
    command      text not null check (command in
                     ('set_temperature', 'set_hvac_mode', 'set_preset_mode', 'water_now')),
    num_value    double precision,
    text_value   text,
    status       text not null default 'pending'
                     check (status in ('pending', 'done', 'failed')),
    requested_at timestamptz not null default now(),
    executed_at  timestamptz,
    error        text,
    -- Who asked. Defaults to the caller's uid, so attribution is automatic and
    -- can't be spoofed by the client. Nullable because Home Assistant writes
    -- back through this table with the service_role key, where auth.uid() is
    -- null — only the app's own inserts carry a user.
    requested_by uuid default auth.uid() references auth.users on delete set null,

    -- Safety bound, required: a stolen session must not be able to cook the
    -- house. 10-30°C = 50-86°F — well outside any setpoint a person would
    -- actually dial in, but short of damage in either direction.
    constraint commands_set_temperature_range check (
        command <> 'set_temperature'
        or (num_value is not null and num_value between 10 and 30)
    ),

    -- The `is not null` guards are load-bearing, not redundant. A CHECK rejects a
    -- row only when it evaluates to FALSE, and `null in ('off', ...)` evaluates to
    -- NULL, not FALSE — so without the guard a set_hvac_mode row with no text_value
    -- would be accepted here and Home Assistant would go on to call
    -- climate.set_hvac_mode with the literal string "None".
    constraint commands_set_hvac_mode_values check (
        command <> 'set_hvac_mode'
        or (text_value is not null
            and text_value in ('off', 'heat', 'cool', 'heat_cool'))
    ),

    constraint commands_set_preset_mode_values check (
        command <> 'set_preset_mode'
        or (text_value is not null and text_value in ('eco', 'none'))
    ),

    -- Thermostat commands may only target a climate entity. Cheap, and it keeps a
    -- malformed or malicious row from aiming a setpoint at some unrelated entity.
    constraint commands_climate_target check (
        command not in ('set_temperature', 'set_hvac_mode', 'set_preset_mode')
        or entity_id like 'climate.%'
    ),

    -- water_now belongs to the parallel watering session, but its bound
    -- lives here too (agreed with them — one table, one poller, one ack
    -- path). num_value is run-seconds; the ESP32 enforces its own max
    -- runtime, cooldown, daily cap and reservoir interlock, so this is
    -- defence in depth, not the safety mechanism.
    constraint commands_water_now_range check (
        command <> 'water_now'
        or (num_value is not null and num_value between 1 and 30
            and entity_id like 'sensor.%_moisture')
    )
);

-- The poller only ever asks for the oldest pending row.
create index if not exists commands_status_lookup
    on commands (status, requested_at);

-- ---------------------------------------------------------------- RLS

-- Writes require sign-in; anon gets no policy at all (see header comment
-- above for why). Home Assistant uses the service_role key, which bypasses
-- RLS entirely, so it needs no policy here either.
--
-- But "authenticated" is NOT the same as "someone who lives here". A Supabase
-- project allows public email sign-up by DEFAULT, and the anon key is compiled
-- into the app binary — so with `to authenticated ... using (true)` alone, a
-- stranger holding that extracted key could POST /auth/v1/signup, receive a
-- perfectly valid authenticated JWT, and start running the thermostat and the
-- pump. Being signed in would prove nothing.
--
-- Hence an explicit allowlist. Membership in command_users is the actual
-- authorization; the JWT only establishes WHO is asking. See the setup note at
-- the bottom of this file — the dashboard setting and this table are belt and
-- braces, and you want both.
create table if not exists command_users (
    user_id    uuid primary key references auth.users on delete cascade,
    note       text,                   -- 'Kalyan's iPhone', 'Divya's iPhone'
    created_at timestamptz not null default now()
);

alter table command_users enable row level security;

-- A member may read their OWN row and nothing else.
--
-- This policy is load-bearing, not a convenience: the allowlist subquery in the
-- commands policies below runs as the CALLING user, so it is itself subject to
-- RLS on this table. Lock command_users down with no SELECT policy at all and
-- that subquery returns zero rows for everyone, `auth.uid() in (...)` is never
-- true, and control silently stops working for legitimate users. Scoping the
-- read to auth.uid() = user_id keeps the lookup working while still preventing
-- anyone from enumerating the household.
drop policy if exists "members read own allowlist row" on command_users;
create policy "members read own allowlist row" on command_users
    for select to authenticated using (auth.uid() = user_id);

alter table commands enable row level security;

drop policy if exists "authenticated inserts commands" on commands;
drop policy if exists "authenticated reads commands"   on commands;
drop policy if exists "allowlisted inserts commands"   on commands;
drop policy if exists "allowlisted reads commands"     on commands;

create policy "allowlisted inserts commands" on commands
    for insert to authenticated
    with check (auth.uid() in (select user_id from command_users));

create policy "allowlisted reads commands" on commands
    for select to authenticated
    using (auth.uid() in (select user_id from command_users));

-- ---------------------------------------------------------------- setup

-- TWO manual steps in the Supabase Dashboard, both required. The SQL above is
-- only half the protection.
--
-- 1. CLOSE PUBLIC SIGN-UP.
--    Authentication -> Sign In / Providers -> turn OFF "Allow new users to
--    sign up". This is ON by default, and leaving it on means anyone holding
--    the anon key extracted from the app binary can mint themselves a valid
--    authenticated JWT whenever they like. The allowlist above would still
--    stop them inserting, but there is no reason to hand out valid sessions
--    to strangers in the first place.
--
-- 2. CREATE EACH HOUSEHOLD USER BY HAND, then allowlist them:
--    Authentication -> Users -> Add user  (email + password; these are the
--    credentials typed into the app's sign-in sheet)
--    then copy that user's UUID and run:
--
--      insert into command_users (user_id, note)
--      values ('00000000-0000-0000-0000-000000000000', 'Kalyan''s iPhone')
--      on conflict (user_id) do nothing;
--
-- To revoke someone's control without deleting their account — they keep
-- reading plants and temperatures, they just stop being able to change
-- anything:
--
--      delete from command_users where user_id = '...';
--
-- Sanity check after setup, run while signed in as a household user:
--      select auth.uid() in (select user_id from command_users) as can_control;
