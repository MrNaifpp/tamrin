-- OpenAI player portraits — SANDBOX, part 1 of 2 (card portraits).
-- Paste the whole file into the Supabase SQL editor of the sandbox project
-- (kpcdinxusxycenfnitjc) and Run. Safe to run twice. All or nothing.
-- Source: supabase/migrations/20261209100000, 20261209100500 and the
-- post_player_portrait function from 20261209110000 (branch feat/openai-integration).

begin;

-- 0. What this needs to exist already. Stops here with a clear message if not.
do $$ begin
  if to_regprocedure('public.claim_player_card_attempt(uuid)') is null then
    raise exception 'Missing player card setup (20260901100000_player_card.sql): claim_player_card_attempt not found';
  end if;
  if to_regnamespace('vault') is null or to_regnamespace('net') is null then
    raise exception 'Missing vault or pg_net';
  end if;
  if to_regclass('storage.buckets') is null then
    raise exception 'Missing storage schema';
  end if;
end $$;

-- 1. Jobs, try refunds, stuck-job sweep, counter lock
-- OpenAI player portraits: one job row per generation.
--
-- A card job is started by the player-portrait Edge Function on behalf of the
-- signed-in player; an award job by announce_match_award for the winner. The
-- OpenAI call runs in the background, so the job row is how the app finds the
-- result again after it was closed or lost its connection mid-wait.
--
-- The try counter itself lives in 20260901100000_player_card.sql
-- (claim_player_card_attempt, limit 3). This file adds what spends and
-- refunds it, and closes the gap that let a player reset it.

create table if not exists public.player_portrait_jobs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('card', 'award')),
  event_id uuid references public.events(id) on delete cascade,
  status text not null default 'running' check (status in ('running', 'done', 'failed')),
  source_url text,
  result_path text,
  error text,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);

create unique index if not exists player_portrait_jobs_one_award
  on public.player_portrait_jobs (event_id) where kind = 'award';
create index if not exists player_portrait_jobs_user
  on public.player_portrait_jobs (user_id, created_at desc);

alter table public.player_portrait_jobs enable row level security;
revoke all on public.player_portrait_jobs from anon, authenticated;
grant select on public.player_portrait_jobs to authenticated;

drop policy if exists "Players read their own portrait jobs" on public.player_portrait_jobs;
create policy "Players read their own portrait jobs"
  on public.player_portrait_jobs for select to authenticated
  using (user_id = auth.uid());

-- Closes card jobs that never finished (the worker hit its wall clock,
-- crashed, or was redeployed before it could record anything) and gives their
-- tries back. A real generation finishes well inside five minutes: the OpenAI
-- call times out at 150 s. A late finish after this is ignored, because
-- finish_player_portrait_job only changes running jobs.
create or replace function public.expire_stale_player_card_jobs(p_user_id uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  with stale as (
    update public.player_portrait_jobs
      set status = 'failed', error = 'timed_out', finished_at = now()
      where user_id = p_user_id and kind = 'card' and status = 'running'
        and created_at <= now() - interval '5 minutes'
      returning id
  )
  select count(*) into v_count from stale;
  if v_count > 0 then
    -- Reached from the player's own session too, where the column guard below
    -- would undo the refund; this marks the write as the server's.
    perform set_config('tamrin.player_card_counter', 'server', true);
    update public.users
      set player_card_attempts = greatest(player_card_attempts - v_count, 0)
      where user_id = p_user_id;
    perform set_config('tamrin.player_card_counter', '', true);
  end if;
  return v_count;
end;
$$;

-- The card page calls this when it opens, so a stuck job never leaves the
-- player spinning on the processing screen.
create or replace function public.expire_my_stale_player_card_jobs()
returns integer
language sql
security definer
set search_path = public
as $$ select public.expire_stale_player_card_jobs(auth.uid()) $$;

-- Starts a card generation, or hands back the one already running.
--
-- A second tap, or a second phone, while OpenAI is still working must not
-- spend another try: a running job younger than five minutes is returned
-- as-is. Older than that it is treated as lost (the function's wall clock is
-- far shorter) and a new try may start.
create or replace function public.begin_player_card_job(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.player_portrait_jobs;
  v_claim record;
begin
  -- One caller at a time per player, so two requests cannot both miss the
  -- running job and both claim a try.
  perform 1 from public.users where user_id = p_user_id for update;
  perform public.expire_stale_player_card_jobs(p_user_id);

  select * into v_job from public.player_portrait_jobs
    where user_id = p_user_id and kind = 'card' and status = 'running'
    order by created_at desc limit 1;
  if v_job.id is not null then
    return jsonb_build_object('status', 'running', 'job_id', v_job.id,
      'attempts_left', greatest(public.player_card_attempt_limit()
        - coalesce((select player_card_attempts from public.users where user_id = p_user_id), 0), 0));
  end if;

  select * into v_claim from public.claim_player_card_attempt(p_user_id);
  if not v_claim.allowed then
    return jsonb_build_object('status', 'no_attempts', 'attempts_left', 0);
  end if;

  insert into public.player_portrait_jobs (user_id, kind)
    values (p_user_id, 'card') returning * into v_job;
  return jsonb_build_object('status', 'started', 'job_id', v_job.id,
    'attempts_left', v_claim.attempts_left);
end;
$$;

-- Records how a job ended. A card job that failed gives its try back: the
-- player was not given a portrait, so it should not count against his three.
-- Only a running job changes, so a retried call refunds once.
create or replace function public.finish_player_portrait_job(
  p_job_id uuid, p_result_path text, p_error text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.player_portrait_jobs;
begin
  update public.player_portrait_jobs
    set status = case when p_error is null then 'done' else 'failed' end,
        result_path = case when p_error is null then p_result_path else null end,
        error = p_error,
        finished_at = now()
    where id = p_job_id and status = 'running'
    returning * into v_job;

  if v_job.id is not null and v_job.kind = 'card' and p_error is not null then
    update public.users
      set player_card_attempts = greatest(player_card_attempts - 1, 0)
      where user_id = v_job.user_id;
  end if;
end;
$$;

revoke all on function public.expire_stale_player_card_jobs(uuid) from public, anon, authenticated;
revoke all on function public.expire_my_stale_player_card_jobs() from public, anon;
grant execute on function public.expire_my_stale_player_card_jobs() to authenticated;
revoke all on function public.begin_player_card_job(uuid) from public, anon, authenticated;
revoke all on function public.finish_player_portrait_job(uuid, text, text) from public, anon, authenticated;

-- "Users can update own row" lets a player write any column of his row,
-- including the try counter. The counter is the server's alone; the publish
-- time is stamped here rather than trusted from the client.
create or replace function public.guard_player_card_columns()
returns trigger
language plpgsql
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated'
     and coalesce(current_setting('tamrin.player_card_counter', true), '') <> 'server' then
    new.player_card_attempts := old.player_card_attempts;
    new.player_card_generated_at := old.player_card_generated_at;
  end if;
  if new.player_card_url is distinct from old.player_card_url then
    new.player_card_generated_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists users_guard_player_card on public.users;
create trigger users_guard_player_card
  before update on public.users
  for each row execute function public.guard_player_card_columns();

-- user_id is not unique on users, so "Users can insert own row" would let a
-- player add a second row with a fresh counter. A row he inserts starts with
-- the count he already has.
create or replace function public.guard_player_card_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.player_card_attempts := coalesce(
      (select max(player_card_attempts) from public.users where user_id = new.user_id), 0);
    new.player_card_generated_at := null;
  end if;
  return new;
end;
$$;

drop trigger if exists users_guard_player_card_insert on public.users;
create trigger users_guard_player_card_insert
  before insert on public.users
  for each row execute function public.guard_player_card_insert();


-- 2. Storage buckets and policies
-- Storage for OpenAI player portraits. Kept apart from
-- 20261209100000_player_portraits.sql because the local test stack has no
-- storage schema; these are checked on the sandbox project.
--
-- player-portraits-private: the raw generated card result, "<user id>/<job id>.png",
--   written by the Edge Function (service role), read and deleted by its owner
--   until he saves his card. Never public.
-- player-cards: what teammates see. "<user id>/card.png" is uploaded by the
--   player from the app after placement; "<user id>/award-<event id>.png" by the
--   Edge Function for a man-of-the-match winner.
--
-- Swift's uuidString is uppercase and auth.uid()::text lowercase, so object
-- names are folded before comparing (as in 20260815100000_avatar_storage_policies.sql).

insert into storage.buckets (id, name, public)
values ('player-portraits-private', 'player-portraits-private', false)
on conflict (id) do nothing;

insert into storage.buckets (id, name, public)
values ('player-cards', 'player-cards', true)
on conflict (id) do nothing;

drop policy if exists "Players read their own portrait results" on storage.objects;
create policy "Players read their own portrait results"
  on storage.objects for select to authenticated
  using (bucket_id = 'player-portraits-private'
         and split_part(lower(name), '/', 1) = auth.uid()::text);

drop policy if exists "Players delete their own portrait results" on storage.objects;
create policy "Players delete their own portrait results"
  on storage.objects for delete to authenticated
  using (bucket_id = 'player-portraits-private'
         and split_part(lower(name), '/', 1) = auth.uid()::text);

drop policy if exists "Player cards are publicly readable" on storage.objects;
create policy "Player cards are publicly readable"
  on storage.objects for select
  using (bucket_id = 'player-cards');

drop policy if exists "Players upload their own card" on storage.objects;
create policy "Players upload their own card"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'player-cards'
              and lower(name) = auth.uid()::text || '/card.png');

drop policy if exists "Players replace their own card" on storage.objects;
create policy "Players replace their own card"
  on storage.objects for update to authenticated
  using (bucket_id = 'player-cards'
         and lower(name) = auth.uid()::text || '/card.png')
  with check (bucket_id = 'player-cards'
              and lower(name) = auth.uid()::text || '/card.png');

-- 3. Database -> player-portrait function call (used by part 2 and the award test)
create or replace function public.post_player_portrait(p_job_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url    text;
  v_secret text;
begin
  select decrypted_secret into v_url
    from vault.decrypted_secrets where name = 'player_portrait_url';
  select decrypted_secret into v_secret
    from vault.decrypted_secrets where name = 'player_portrait_secret';

  if v_url is null or v_url = '' then
    return;
  end if;

  perform net.http_post(
    url     := v_url,
    headers := jsonb_build_object(
                 'Content-Type', 'application/json',
                 'Authorization', 'Bearer ' || coalesce(v_secret, '')),
    body    := jsonb_build_object('job_id', p_job_id)
  );
end;
$$;

revoke all on function public.post_player_portrait(uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';

commit;

-- Check: every line should say true.
select to_regclass('public.player_portrait_jobs') is not null as jobs_table,
       to_regprocedure('public.begin_player_card_job(uuid)') is not null as begin_fn,
       to_regprocedure('public.expire_my_stale_player_card_jobs()') is not null as sweep_fn,
       to_regprocedure('public.post_player_portrait(uuid)') is not null as post_fn,
       (select count(*) = 2 from storage.buckets where id in ('player-cards','player-portraits-private')) as buckets,
       (select count(*) = 2 from pg_trigger where tgname in ('users_guard_player_card','users_guard_player_card_insert')) as guards;
