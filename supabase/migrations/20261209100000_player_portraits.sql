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

notify pgrst, 'reload schema';
