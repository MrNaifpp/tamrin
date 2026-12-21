-- Production go-live bundle for 1.10 (everything on staging since 1.8).
--
-- Run ONCE in production's SQL editor. Everything between begin and commit
-- lands together or not at all: if any statement fails, nothing is applied.
--
-- Applies the 19 migrations below, verbatim from supabase/migrations/, then
-- records them in schema_migrations.
--
-- NOT included, on purpose:
--   20261101100000_apns_provider_token (already live on production since 2026-11-01);
--   20260929120000_unpaid_workout_blocks_registration (still held).
--
-- Before running: deploy send-push and player-portrait to production and set
-- OPENAI_API_KEY and OPENAI_IMAGE_MODEL. No vault entries are needed: since
-- 20261221100000 nothing calls post_player_portrait.

begin;

-- ===== 20260901100000_player_card =====
-- The player card: a generated portrait a member makes once and teammates see.
--
-- Three columns and one function. The function is the point of the migration.
--
-- Generating a card costs real money on every attempt, so the cap on attempts
-- cannot live in the app. A counter the client keeps is a counter the client
-- can reset — reinstall the app, or call the Edge Function directly, and the
-- bill is unbounded. `claim_player_card_attempt` moves the decision to the one
-- place that cannot be bypassed: it increments and checks in a single
-- statement, and the Edge Function spends nothing until it returns true.

alter table public.users
  add column if not exists player_card_url text,
  add column if not exists player_card_generated_at timestamptz,
  add column if not exists player_card_attempts integer not null default 0;

-- How many times one person may generate. Kept here rather than in the
-- function body so raising it is a one-line migration.
create or replace function public.player_card_attempt_limit()
returns integer
language sql
immutable
as $$ select 3 $$;

-- Takes one attempt if any are left.
--
-- `update ... returning` rather than select-then-update: two people cannot
-- race it, and neither can one person tapping "try again" twice. The row lock
-- the update takes is what makes the count true.
create or replace function public.claim_player_card_attempt(p_user_id uuid)
returns table (allowed boolean, attempts_used integer, attempts_left integer)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_limit integer := public.player_card_attempt_limit();
  v_used integer;
begin
  update public.users
    set player_card_attempts = player_card_attempts + 1
    where user_id = p_user_id
      and player_card_attempts < v_limit
    returning player_card_attempts into v_used;

  if v_used is null then
    -- Either the row is missing or the attempts are spent. Report what is
    -- left rather than raising: the caller shows the member a count, and an
    -- exception carries no count.
    select player_card_attempts into v_used
      from public.users where user_id = p_user_id;
    return query select false, coalesce(v_used, 0), greatest(v_limit - coalesce(v_used, 0), 0);
    return;
  end if;

  return query select true, v_used, greatest(v_limit - v_used, 0);
end;
$$;

revoke all on function public.claim_player_card_attempt(uuid) from public, anon, authenticated;

-- How many are left, for the screen that has to say so before spending one.
create or replace function public.player_card_attempts_left()
returns integer
language sql
security definer
set search_path = public
stable
as $$
  select greatest(
    public.player_card_attempt_limit()
      - coalesce((select player_card_attempts from public.users where user_id = auth.uid()), 0),
    0
  )
$$;

grant execute on function public.player_card_attempts_left() to authenticated;

-- The card has to reach the people it is for. `get_event_participants` is what
-- a teammate's sheet reads, so the column joins the roster beside the avatar it
-- sits next to on screen.
--
-- Re-issued whole rather than patched: the function has been redefined seven
-- times across branches that meet out of order, and 20260830170000 exists
-- precisely because a partial redefinition once took columns back out of every
-- roster. This is that same body with one column added.
create or replace function public.get_event_participants_lifecycle_impl(p_event_id uuid)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_event public.events;
  v_uid uuid := auth.uid();
begin
  select * into v_event from public.events where id = p_event_id;
  if v_event.id is null then
    raise exception 'Event not found';
  end if;
  if not public.is_workspace_member(v_event.workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;

  return (
    select coalesce(
      json_agg(row_to_json(x) order by x.is_waitlisted asc, x.joined_at asc),
      '[]'::json)
    from (
      select
        ep.id as participant_id,
        ep.user_id,
        ep.created_at as joined_at,
        coalesce(usr.name, au.email, ep.guest_name) as display_name,
        usr.avatar_url,
        usr.player_card_url,
        usr.postion as player_position,
        ep.payment_status,
        ep.payment_provider,
        ep.payment_declared_at,
        case when v_uid = v_event.creator_id or v_uid = ep.user_id or v_uid = ep.added_by
          then ep.payment_method_id else null end as payment_method_id,
        case when v_uid = v_event.creator_id or v_uid = ep.user_id or v_uid = ep.added_by
          then ep.paid_to_number else null end as paid_to_number,
        case when v_uid = v_event.creator_id or v_uid = ep.user_id or v_uid = ep.added_by
          then ep.paid_to_iban else null end as paid_to_iban,
        case when v_uid = v_event.creator_id or v_uid = ep.user_id or v_uid = ep.added_by
          then ep.paid_to_account_number else null end as paid_to_account_number,
        case when v_uid = v_event.creator_id or v_uid = ep.user_id or v_uid = ep.added_by
          then ep.paid_price_per_person else null end as paid_price_per_person,
        case when v_uid = v_event.creator_id or v_uid = ep.user_id
          then ep.payment_group_size else null end as payment_group_size,
        ep.guest_name,
        ep.added_by,
        ep.added_manually,
        ep.guest_only,
        case when v_uid = v_event.creator_id
          then ep.payment_reminder_sent_at else null end as payment_reminder_sent_at,
        false as is_waitlisted
      from public.event_participants ep
      left join auth.users au on au.id = ep.user_id
      left join public.users usr on usr.user_id = ep.user_id
      where ep.event_id = p_event_id

      union all

      select
        ew.user_id as participant_id,
        ew.user_id,
        ew.joined_at,
        coalesce(usr.name, au.email) as display_name,
        usr.avatar_url,
        usr.player_card_url,
        null::text as player_position,
        null::text as payment_status,
        null::text as payment_provider,
        null::timestamptz as payment_declared_at,
        null::uuid as payment_method_id,
        null::text as paid_to_number,
        null::text as paid_to_iban,
        null::text as paid_to_account_number,
        null::decimal as paid_price_per_person,
        null::int as payment_group_size,
        null::text as guest_name,
        null::uuid as added_by,
        false as added_manually,
        false as guest_only,
        null::timestamptz as payment_reminder_sent_at,
        true as is_waitlisted
      from public.event_waitlist ew
      left join auth.users au on au.id = ew.user_id
      left join public.users usr on usr.user_id = ew.user_id
      where ew.event_id = p_event_id
    ) x
  );
end;
$$;

notify pgrst, 'reload schema';

-- ===== 20260914100000_match_awards =====
-- Man of the match: three frozen nominees, secret changeable ballots, 24h poll.
-- Registered seats are the attendance proxy; waitlist rows live elsewhere.
create table public.match_award_settings (
  singleton boolean primary key default true check (singleton),
  enabled_at timestamptz not null default now()
);
insert into public.match_award_settings default values;
create table public.match_award_polls (
  event_id uuid primary key references public.events(id) on delete cascade,
  opened_at timestamptz not null default now(),
  closes_at timestamptz not null default now() + interval '24 hours',
  result_announced_at timestamptz
);
create index match_award_pending_results on public.match_award_polls(closes_at) where result_announced_at is null;
create table public.match_award_candidates (
  event_id uuid not null references public.match_award_polls(event_id) on delete cascade,
  participant_id uuid not null,
  user_id uuid references auth.users(id) on delete set null,
  name text not null,
  position text not null default '',
  portrait_url text,
  avatar_url text,
  ordinal integer not null check (ordinal between 1 and 3),
  primary key (event_id, participant_id),
  unique (event_id, ordinal)
);
create table public.match_award_voters (
  event_id uuid not null references public.match_award_polls(event_id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  primary key (event_id, user_id)
);
create table public.match_award_votes (
  event_id uuid not null,
  user_id uuid not null,
  participant_id uuid not null,
  updated_at timestamptz not null default now(),
  primary key (event_id, user_id),
  foreign key (event_id, user_id) references public.match_award_voters on delete cascade,
  foreign key (event_id, participant_id) references public.match_award_candidates on delete cascade
);
-- No direct reads, even by the organizer: RPCs disclose only your own ballot
-- until the deadline. Private ballots never appear in a roster or push payload.
alter table public.match_award_settings enable row level security;
alter table public.match_award_polls enable row level security;
alter table public.match_award_candidates enable row level security;
alter table public.match_award_voters enable row level security;
alter table public.match_award_votes enable row level security;
revoke all on public.match_award_settings, public.match_award_polls,
  public.match_award_candidates, public.match_award_voters, public.match_award_votes
  from public, anon, authenticated;
create unique index match_award_push_once on public.push_outbox(event_id, type, user_id)
  where type in ('match_award_nominate', 'match_award_vote', 'match_award_result');

create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  players jsonb;
  total integer;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now() - interval '5 minutes'
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url,
    'votes', case when closed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when closed then total else null end,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid));
end $$;

create or replace function public.nominate_match_award(p_event_id uuid, p_participant_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.events; uid uuid := auth.uid(); existing uuid[]; requested uuid[];
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  -- Serialize nominations, retries and voting against the same event.
  select * into e from public.events where id=p_event_id for update;
  if e.id is null or not public.is_workspace_owner(e.workspace_id,uid) then
    raise exception 'Only the organizer can nominate';
  end if;
  if e.cancelled_at is not null or e.published_at is null then raise exception 'Event unavailable'; end if;
  if cardinality(p_participant_ids) is distinct from 3 or
    (select count(distinct x) from unnest(p_participant_ids) x) <> 3 then
    raise exception 'Choose exactly three different players';
  end if;
  select array_agg(x order by x) into requested from unnest(p_participant_ids) x;
  select array_agg(participant_id order by participant_id) into existing
    from public.match_award_candidates where event_id=e.id;
  if existing is not null then
    if existing = requested then return public.get_match_award(e.id); end if;
    raise exception 'Nominations are already published';
  end if;
  if coalesce(e.end_date,e.start_date) > now()-interval '5 minutes'
    or coalesce(e.end_date,e.start_date) < now()-interval '48 hours'
    or coalesce(e.end_date,e.start_date) < (select enabled_at from public.match_award_settings) then
    raise exception 'Nomination window is closed';
  end if;
  if (select count(*) from public.event_participants where event_id=e.id
    and id=any(p_participant_ids) and payment_status in ('pending','confirmed')) <> 3 then
    raise exception 'Nominees must hold seats in this event';
  end if;
  insert into public.match_award_polls(event_id) values(e.id);
  insert into public.match_award_candidates(event_id,participant_id,user_id,name,position,portrait_url,avatar_url,ordinal)
    select e.id,ep.id,ep.user_id,coalesce(u.name,ep.guest_name,'لاعب'),coalesce(u.postion,''),
      u.player_card_url,u.avatar_url,ids.n
    from unnest(p_participant_ids) with ordinality ids(id,n)
    join public.event_participants ep on ep.id=ids.id
    left join public.users u on u.user_id=ep.user_id;
  insert into public.match_award_voters(event_id,user_id)
    select distinct e.id,user_id from public.event_participants
    where event_id=e.id and user_id is not null and payment_status in ('pending','confirmed');
  insert into public.push_outbox(user_id,type,event_id)
    select user_id,'match_award_vote',e.id from public.match_award_voters where event_id=e.id
    on conflict do nothing;
  return public.get_match_award(e.id);
end $$;

create or replace function public.vote_match_award(p_event_id uuid,p_participant_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.events; uid uuid := auth.uid(); p public.match_award_polls;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id=p_event_id for update;
  if e.id is null or not public.is_workspace_member(e.workspace_id,uid) then raise exception 'Not a workspace member'; end if;
  select * into p from public.match_award_polls where event_id=e.id;
  if e.cancelled_at is not null or e.published_at is null or p.event_id is null or clock_timestamp() >= p.closes_at then raise exception 'Voting is closed'; end if;
  if not exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid) then
    raise exception 'Only registered players can vote';
  end if;
  if not exists(select 1 from public.match_award_candidates where event_id=e.id and participant_id=p_participant_id) then
    raise exception 'Choose a nominated player';
  end if;
  -- One account, one vote. A nominee may vote too, including for themselves.
  insert into public.match_award_votes(event_id,user_id,participant_id)
    values(e.id,uid,p_participant_id)
    on conflict(event_id,user_id) do update set participant_id=excluded.participant_id,updated_at=now();
  return public.get_match_award(e.id);
end $$;

create or replace function public.get_my_match_awards()
returns jsonb language plpgsql security definer set search_path = public as $$
declare result jsonb := '[]'; item jsonb; e record;
begin
  if auth.uid() is null then raise exception 'Not authenticated'; end if;
  for e in
    select ev.id from public.events ev
    left join public.match_award_polls p on p.event_id=ev.id
    where public.is_workspace_member(ev.workspace_id,auth.uid())
      and ev.cancelled_at is null and ev.published_at is not null
      and ((p.event_id is null and public.is_workspace_owner(ev.workspace_id,auth.uid())
        and coalesce(ev.end_date,ev.start_date) between greatest(now()-interval '48 hours',
          (select enabled_at from public.match_award_settings)) and now()-interval '5 minutes')
      or (p.closes_at > now()-interval '24 hours' and
        (public.is_workspace_owner(ev.workspace_id,auth.uid()) or exists(
          select 1 from public.match_award_voters v where v.event_id=ev.id and v.user_id=auth.uid()))))
    order by coalesce(p.opened_at,ev.end_date,ev.start_date) desc limit 20
  loop
    item := public.get_match_award(e.id);
    if item->>'status' <> 'unavailable' and
      (item->>'status' <> 'nomination' or (item->>'canNominate')::boolean) then
      result := result || jsonb_build_array(item);
    end if;
  end loop;
  return result;
end $$;

-- Server clock, once a minute. Unique outbox keys make retries and concurrent
-- cron runs harmless. Rollout timestamp prevents nudging old games on deploy.
create or replace function public.enqueue_match_award_notifications()
returns void language plpgsql security definer set search_path = public as $$
declare poll record;
begin
  insert into public.push_outbox(user_id,type,event_id)
    select w.owner_id,'match_award_nominate',e.id from public.events e
    join public.workspaces w on w.id=e.workspace_id
    where e.published_at is not null and e.cancelled_at is null
      and coalesce(e.end_date,e.start_date) between greatest(now()-interval '48 hours',
        (select enabled_at from public.match_award_settings)) and now()-interval '5 minutes'
      and not exists(select 1 from public.match_award_polls where event_id=e.id)
      and not exists(select 1 from public.push_outbox where event_id=e.id and type='match_award_nominate' and user_id=w.owner_id)
      and (select count(*) from public.event_participants ep where ep.event_id=e.id
        and ep.payment_status in ('pending','confirmed')) >= 3
    on conflict do nothing;
  for poll in select * from public.match_award_polls
    where closes_at <= now() and result_announced_at is null for update skip locked
  loop
    insert into public.push_outbox(user_id,type,event_id)
      select v.user_id,'match_award_result',poll.event_id from public.match_award_voters v
      join public.events e on e.id=v.event_id
      where v.event_id=poll.event_id and e.cancelled_at is null
        and public.is_workspace_member(e.workspace_id,v.user_id)
      on conflict do nothing;
    update public.match_award_polls set result_announced_at=now() where event_id=poll.event_id;
  end loop;
end $$;
revoke all on function public.get_match_award(uuid),public.get_my_match_awards(),
  public.nominate_match_award(uuid,uuid[]),public.vote_match_award(uuid,uuid),
  public.enqueue_match_award_notifications() from public,anon,authenticated;
grant execute on function public.get_match_award(uuid),public.get_my_match_awards(),
  public.nominate_match_award(uuid,uuid[]),public.vote_match_award(uuid,uuid) to authenticated;
select cron.schedule('match-award-notifications','* * * * *',$$select public.enqueue_match_award_notifications();$$);
notify pgrst,'reload schema';

-- ===== 20261009100000_lineup_thoughts =====
-- Thoughts on the lineup, «خواطر التشكيلة».
--
-- Once the split is out, each player may leave one short thought on it, the
-- way a note sits over a face in Instagram. Anyone in the exercise reacts to
-- a thought with one emoji, the way a WhatsApp message takes one reaction per
-- person, or answers it in a line. Everyone also says what they make of the
-- split as a whole: balanced, fire, or unfair.
--
-- Who takes part is exactly who may read the published lineup: the organizer,
-- and every account holding a seat. A draft has no thoughts.
--
-- A thought is about tonight. It stops being shown, and stops taking
-- reactions, a day after the exercise ends. Verdict counts stay readable.
--
-- All four tables are RPC only: RLS on with no policies, no grants.

create table if not exists public.lineup_thoughts (
  event_id   uuid not null references public.events(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  body       text not null check (char_length(btrim(body)) between 1 and 60),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (event_id, user_id)
);

create table if not exists public.lineup_thought_reactions (
  event_id   uuid not null,
  author_id  uuid not null,
  reactor_id uuid not null references auth.users(id) on delete cascade,
  emoji      text not null check (emoji in ('👍', '😂', '🔥', '💪', '😤', '❤️')),
  created_at timestamptz not null default now(),
  primary key (event_id, author_id, reactor_id),
  foreign key (event_id, author_id)
    references public.lineup_thoughts(event_id, user_id) on delete cascade
);

create table if not exists public.lineup_thought_replies (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid not null,
  author_id  uuid not null,
  replier_id uuid not null references auth.users(id) on delete cascade,
  body       text not null check (char_length(btrim(body)) between 1 and 60),
  created_at timestamptz not null default now(),
  foreign key (event_id, author_id)
    references public.lineup_thoughts(event_id, user_id) on delete cascade
);

create index if not exists idx_lineup_thought_replies_thought
  on public.lineup_thought_replies(event_id, author_id, created_at);

create table if not exists public.lineup_verdicts (
  event_id   uuid not null references public.events(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  verdict    text not null check (verdict in ('balanced', 'fire', 'unfair')),
  updated_at timestamptz not null default now(),
  primary key (event_id, user_id)
);

alter table public.lineup_thoughts enable row level security;
alter table public.lineup_thought_reactions enable row level security;
alter table public.lineup_thought_replies enable row level security;
alter table public.lineup_verdicts enable row level security;
revoke all on table public.lineup_thoughts from public, anon, authenticated;
revoke all on table public.lineup_thought_reactions from public, anon, authenticated;
revoke all on table public.lineup_thought_replies from public, anon, authenticated;
revoke all on table public.lineup_verdicts from public, anon, authenticated;

-- --------------------------------------------------------------------------
-- The same line get_event_lineup draws: the organizer, or a seat holder once
-- the lineup is published. Here a draft does not count even for the
-- organizer, since nobody else could answer him.
-- --------------------------------------------------------------------------
create or replace function public.can_join_lineup_talk(p_event_id uuid, p_uid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.events e
    join public.event_lineups l on l.event_id = e.id and l.status = 'published'
    where e.id = p_event_id
      and (
        public.is_workspace_owner(e.workspace_id, p_uid)
        or exists (
          select 1 from public.event_participants p
          where p.event_id = e.id and p.user_id = p_uid
        )
      )
  )
$$;

-- Thoughts are about tonight: open until a day after the exercise ends.
create or replace function public.lineup_talk_is_open(p_event_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select now() < coalesce(e.end_date, e.start_date) + interval '1 day'
    from public.events e
    where e.id = p_event_id
  ), false)
$$;

revoke execute on function public.can_join_lineup_talk(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.lineup_talk_is_open(uuid) from public, anon, authenticated;

-- --------------------------------------------------------------------------
-- Reading. Null when the caller may not take part, so the app shows nothing
-- rather than an error.
-- --------------------------------------------------------------------------
create or replace function public.get_lineup_talk(p_event_id uuid)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_open boolean;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.can_join_lineup_talk(p_event_id, v_uid) then return null; end if;

  v_open := public.lineup_talk_is_open(p_event_id);

  return json_build_object(
    'is_open', v_open,
    'thoughts', case when not v_open then '[]'::json else (
      select coalesce(json_agg(json_build_object(
        'user_id', t.user_id,
        'name', coalesce(nullif(btrim(u.name), ''), 'لاعب'),
        'body', t.body,
        'updated_at', t.updated_at,
        'reactions', (
          select coalesce(json_agg(json_build_object(
            'user_id', r.reactor_id,
            'name', coalesce(nullif(btrim(ru.name), ''), 'لاعب'),
            'emoji', r.emoji
          ) order by r.created_at), '[]'::json)
          from public.lineup_thought_reactions r
          left join public.users ru on ru.user_id = r.reactor_id
          where r.event_id = t.event_id and r.author_id = t.user_id
        ),
        'replies', (
          select coalesce(json_agg(json_build_object(
            'id', rp.id,
            'user_id', rp.replier_id,
            'name', coalesce(nullif(btrim(pu.name), ''), 'لاعب'),
            'body', rp.body,
            'created_at', rp.created_at
          ) order by rp.created_at), '[]'::json)
          from public.lineup_thought_replies rp
          left join public.users pu on pu.user_id = rp.replier_id
          where rp.event_id = t.event_id and rp.author_id = t.user_id
        )
      ) order by t.updated_at desc), '[]'::json)
      from public.lineup_thoughts t
      left join public.users u on u.user_id = t.user_id
      where t.event_id = p_event_id
    ) end,
    'verdicts', json_build_object(
      'balanced', (select count(*) from public.lineup_verdicts where event_id = p_event_id and verdict = 'balanced'),
      'fire', (select count(*) from public.lineup_verdicts where event_id = p_event_id and verdict = 'fire'),
      'unfair', (select count(*) from public.lineup_verdicts where event_id = p_event_id and verdict = 'unfair')
    ),
    'my_verdict', (
      select verdict from public.lineup_verdicts
      where event_id = p_event_id and user_id = v_uid
    )
  );
end;
$$;

-- Shared guard for every write: allowed in, and the conversation still open.
create or replace function public.require_lineup_talk(p_event_id uuid, p_uid uuid)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if p_uid is null then raise exception 'Not authenticated'; end if;
  if not public.can_join_lineup_talk(p_event_id, p_uid) then
    raise exception 'Only players in this exercise can join the lineup talk';
  end if;
  if not public.lineup_talk_is_open(p_event_id) then
    raise exception 'The lineup talk has closed';
  end if;
end;
$$;

revoke execute on function public.require_lineup_talk(uuid, uuid) from public, anon, authenticated;

-- A burst of reactions is one notification, not ten: one per kind per
-- thought every ten minutes.
create or replace function public.notify_lineup_thought_author(
  p_event_id uuid, p_author_id uuid, p_actor_id uuid, p_type text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_author_id = p_actor_id then return; end if;
  if exists (
    select 1 from public.push_outbox
    where user_id = p_author_id and event_id = p_event_id and type = p_type
      and created_at > now() - interval '10 minutes'
  ) then
    return;
  end if;
  insert into public.push_outbox (user_id, type, event_id)
  values (p_author_id, p_type, p_event_id);
end;
$$;

revoke execute on function public.notify_lineup_thought_author(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- --------------------------------------------------------------------------
-- Writing.
-- --------------------------------------------------------------------------

-- Empty or null takes the thought down. A new text is a new thought: the
-- reactions and replies were to the old one, so they go with it.
create or replace function public.set_lineup_thought(p_event_id uuid, p_body text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_body text := btrim(coalesce(p_body, ''));
  v_previous text;
begin
  perform public.require_lineup_talk(p_event_id, v_uid);

  if v_body = '' then
    delete from public.lineup_thoughts where event_id = p_event_id and user_id = v_uid;
    return public.get_lineup_talk(p_event_id);
  end if;
  if char_length(v_body) > 60 then
    raise exception 'A thought is at most 60 characters';
  end if;

  select body into v_previous
  from public.lineup_thoughts
  where event_id = p_event_id and user_id = v_uid;

  if v_previous is null then
    insert into public.lineup_thoughts (event_id, user_id, body)
    values (p_event_id, v_uid, v_body);
  elsif v_previous is distinct from v_body then
    delete from public.lineup_thought_reactions where event_id = p_event_id and author_id = v_uid;
    delete from public.lineup_thought_replies where event_id = p_event_id and author_id = v_uid;
    update public.lineup_thoughts
    set body = v_body, updated_at = now()
    where event_id = p_event_id and user_id = v_uid;
  end if;

  return public.get_lineup_talk(p_event_id);
end;
$$;

-- One reaction per person per thought; null takes it back.
create or replace function public.react_to_lineup_thought(
  p_event_id uuid, p_author_id uuid, p_emoji text
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  perform public.require_lineup_talk(p_event_id, v_uid);

  if not exists (
    select 1 from public.lineup_thoughts where event_id = p_event_id and user_id = p_author_id
  ) then
    raise exception 'That thought is no longer there';
  end if;

  if p_emoji is null or btrim(p_emoji) = '' then
    delete from public.lineup_thought_reactions
    where event_id = p_event_id and author_id = p_author_id and reactor_id = v_uid;
  else
    insert into public.lineup_thought_reactions (event_id, author_id, reactor_id, emoji)
    values (p_event_id, p_author_id, v_uid, p_emoji)
    on conflict (event_id, author_id, reactor_id)
      do update set emoji = excluded.emoji, created_at = now();
    perform public.notify_lineup_thought_author(
      p_event_id, p_author_id, v_uid, 'lineup_thought_reacted');
  end if;

  return public.get_lineup_talk(p_event_id);
end;
$$;

create or replace function public.reply_to_lineup_thought(
  p_event_id uuid, p_author_id uuid, p_body text
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_body text := btrim(coalesce(p_body, ''));
begin
  perform public.require_lineup_talk(p_event_id, v_uid);

  if v_body = '' then raise exception 'A reply cannot be empty'; end if;
  if char_length(v_body) > 60 then raise exception 'A reply is at most 60 characters'; end if;
  if not exists (
    select 1 from public.lineup_thoughts where event_id = p_event_id and user_id = p_author_id
  ) then
    raise exception 'That thought is no longer there';
  end if;

  insert into public.lineup_thought_replies (event_id, author_id, replier_id, body)
  values (p_event_id, p_author_id, v_uid, v_body);
  perform public.notify_lineup_thought_author(
    p_event_id, p_author_id, v_uid, 'lineup_thought_replied');

  return public.get_lineup_talk(p_event_id);
end;
$$;

-- Your own reply, or any reply under your own thought.
create or replace function public.delete_lineup_thought_reply(p_reply_id uuid)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_reply public.lineup_thought_replies;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  select * into v_reply from public.lineup_thought_replies where id = p_reply_id;
  if v_reply.id is null then raise exception 'That reply is no longer there'; end if;
  if v_reply.replier_id <> v_uid and v_reply.author_id <> v_uid then
    raise exception 'Only the writer or the thought''s author can remove a reply';
  end if;
  delete from public.lineup_thought_replies where id = p_reply_id;
  return public.get_lineup_talk(v_reply.event_id);
end;
$$;

-- What you make of the split as a whole; null takes it back.
create or replace function public.set_lineup_verdict(p_event_id uuid, p_verdict text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  perform public.require_lineup_talk(p_event_id, v_uid);

  if p_verdict is null or btrim(p_verdict) = '' then
    delete from public.lineup_verdicts where event_id = p_event_id and user_id = v_uid;
  else
    insert into public.lineup_verdicts (event_id, user_id, verdict)
    values (p_event_id, v_uid, p_verdict)
    on conflict (event_id, user_id)
      do update set verdict = excluded.verdict, updated_at = now();
  end if;

  return public.get_lineup_talk(p_event_id);
end;
$$;

revoke execute on function public.get_lineup_talk(uuid) from public, anon;
grant execute on function public.get_lineup_talk(uuid) to authenticated;
revoke execute on function public.set_lineup_thought(uuid, text) from public, anon;
grant execute on function public.set_lineup_thought(uuid, text) to authenticated;
revoke execute on function public.react_to_lineup_thought(uuid, uuid, text) from public, anon;
grant execute on function public.react_to_lineup_thought(uuid, uuid, text) to authenticated;
revoke execute on function public.reply_to_lineup_thought(uuid, uuid, text) from public, anon;
grant execute on function public.reply_to_lineup_thought(uuid, uuid, text) to authenticated;
revoke execute on function public.delete_lineup_thought_reply(uuid) from public, anon;
grant execute on function public.delete_lineup_thought_reply(uuid) to authenticated;
revoke execute on function public.set_lineup_verdict(uuid, text) from public, anon;
grant execute on function public.set_lineup_verdict(uuid, text) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261009110000_registration_reactions =====
-- Reactions on a registration, the way a WhatsApp group reacts to "I'm in".
--
-- Anyone in the group answers someone's seat with one emoji. The reaction
-- belongs to the seat row, so a guest or a manually added player can be
-- cheered too; only an account holder is notified.
--
-- The server also says what was notable about each registration, so the app
-- can put the fitting emoji first: the first to register, the one who took
-- the last seat, a first exercise with this group, a return after weeks away,
-- or someone who brought company.
--
-- RPC only: RLS on with no policies, no grants.

create table if not exists public.registration_reactions (
  participant_id uuid not null references public.event_participants(id) on delete cascade,
  reactor_id     uuid not null references auth.users(id) on delete cascade,
  emoji          text not null check (emoji in
                   ('👏', '🔥', '💪', '😂', '❤️', '🥇', '🔒', '👋', '🎉', '🤝')),
  created_at     timestamptz not null default now(),
  primary key (participant_id, reactor_id)
);

alter table public.registration_reactions enable row level security;
revoke all on table public.registration_reactions from public, anon, authenticated;

-- What stands out about one seat. Most specific first.
create or replace function public.registration_context(p_participant_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_seat public.event_participants;
  v_event public.events;
  v_seated int;
  v_previous timestamptz;
begin
  select * into v_seat from public.event_participants where id = p_participant_id;
  if v_seat.id is null then return null; end if;
  select * into v_event from public.events where id = v_seat.event_id;

  select count(*) into v_seated
  from public.event_participants
  where event_id = v_seat.event_id;

  if v_event.max_participants is not null
     and v_seated >= v_event.max_participants
     and not exists (
       select 1 from public.event_participants
       where event_id = v_seat.event_id and created_at > v_seat.created_at
     ) then
    return 'last_seat';
  end if;

  if not exists (
    select 1 from public.event_participants
    where event_id = v_seat.event_id and created_at < v_seat.created_at
  ) then
    return 'first';
  end if;

  if v_seat.user_id is not null then
    select max(e.start_date) into v_previous
    from public.event_participants p
    join public.events e on e.id = p.event_id
    where p.user_id = v_seat.user_id
      and e.workspace_id = v_event.workspace_id
      and e.id <> v_event.id
      and e.start_date < v_event.start_date
      and e.cancelled_at is null;

    if v_previous is null then return 'newcomer'; end if;
    if v_previous < v_event.start_date - interval '21 days' then return 'returning'; end if;

    if exists (
      select 1 from public.event_participants g
      where g.event_id = v_seat.event_id and g.user_id is null and g.added_by = v_seat.user_id
    ) then
      return 'with_guests';
    end if;
  end if;

  return null;
end;
$$;

revoke execute on function public.registration_context(uuid) from public, anon, authenticated;

-- Every seat in the exercise with its context and reactions. Null for anyone
-- outside the group.
create or replace function public.get_registration_reactions(p_event_id uuid)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_workspace uuid;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  select workspace_id into v_workspace from public.events where id = p_event_id;
  if v_workspace is null or not public.is_workspace_member(v_workspace, v_uid) then
    return null;
  end if;

  return (
    select coalesce(json_agg(json_build_object(
      'participant_id', p.id,
      'context', public.registration_context(p.id),
      'reactions', (
        select coalesce(json_agg(json_build_object(
          'user_id', r.reactor_id,
          'name', coalesce(nullif(btrim(u.name), ''), 'لاعب'),
          'emoji', r.emoji
        ) order by r.created_at), '[]'::json)
        from public.registration_reactions r
        left join public.users u on u.user_id = r.reactor_id
        where r.participant_id = p.id
      )
    ) order by p.created_at), '[]'::json)
    from public.event_participants p
    where p.event_id = p_event_id
  );
end;
$$;

-- One reaction per person per seat; null takes it back. Open from
-- registration until a day after the exercise ends.
create or replace function public.react_to_registration(p_participant_id uuid, p_emoji text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_seat public.event_participants;
  v_event public.events;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  select * into v_seat from public.event_participants where id = p_participant_id;
  if v_seat.id is null then raise exception 'That registration is no longer there'; end if;
  select * into v_event from public.events where id = v_seat.event_id;

  if not public.is_workspace_member(v_event.workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if v_event.cancelled_at is not null
     or now() >= coalesce(v_event.end_date, v_event.start_date) + interval '1 day' then
    raise exception 'Reactions on this exercise have closed';
  end if;

  if p_emoji is null or btrim(p_emoji) = '' then
    delete from public.registration_reactions
    where participant_id = p_participant_id and reactor_id = v_uid;
  else
    insert into public.registration_reactions (participant_id, reactor_id, emoji)
    values (p_participant_id, v_uid, p_emoji)
    on conflict (participant_id, reactor_id)
      do update set emoji = excluded.emoji, created_at = now();

    -- A burst of reactions is one notification: one per ten minutes.
    if v_seat.user_id is not null
       and v_seat.user_id <> v_uid
       and not exists (
         select 1 from public.push_outbox
         where user_id = v_seat.user_id and event_id = v_seat.event_id
           and type = 'registration_reacted'
           and created_at > now() - interval '10 minutes'
       ) then
      insert into public.push_outbox (user_id, type, event_id)
      values (v_seat.user_id, 'registration_reacted', v_seat.event_id);
    end if;
  end if;

  return public.get_registration_reactions(v_seat.event_id);
end;
$$;

revoke execute on function public.get_registration_reactions(uuid) from public, anon;
grant execute on function public.get_registration_reactions(uuid) to authenticated;
revoke execute on function public.react_to_registration(uuid, text) from public, anon;
grant execute on function public.react_to_registration(uuid, text) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261016100000_match_award_walkout =====
-- Man of the match, second pass:
--   * The poll lasts one hour, and closes early once every voter has voted.
--   * One winner. A tie goes to the player who reached the top count first.
--   * The organizer tags each nominee with a home region for the walkout map.
--   * After the result, the team cheers the winner: one emoji and a short note each.

alter table public.match_award_polls
  alter column closes_at set default now() + interval '1 hour',
  add column winner_participant_id uuid;

alter table public.match_award_candidates
  add column region_id text check (region_id in (
    'sa-01','sa-02','sa-03','sa-04','sa-05','sa-06','sa-07',
    'sa-08','sa-09','sa-10','sa-11','sa-12','sa-14'));

create table public.match_award_cheers (
  event_id uuid not null references public.match_award_polls(event_id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  emoji text check (emoji in ('👏','🔥','🐐','💪','😂','❤️')),
  note text check (char_length(note) between 1 and 60),
  updated_at timestamptz not null default now(),
  primary key (event_id, user_id),
  check (emoji is not null or note is not null)
);
alter table public.match_award_cheers enable row level security;
revoke all on public.match_award_cheers from public, anon, authenticated;

drop index public.match_award_push_once;
create unique index match_award_push_once on public.push_outbox(event_id, type, user_id)
  where type in ('match_award_nominate', 'match_award_vote', 'match_award_result', 'match_award_won');

-- Most votes wins. On a tie, the nominee whose current ballots were all in
-- first wins: their latest ballot is the moment they reached the top count.
create or replace function public.match_award_winner(p_event_id uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select v.participant_id
  from public.match_award_votes v
  join public.match_award_candidates c
    on c.event_id = v.event_id and c.participant_id = v.participant_id
  where v.event_id = p_event_id
  group by v.participant_id, c.ordinal
  order by count(*) desc, max(v.updated_at), c.ordinal
  limit 1
$$;

-- Runs once per poll, from the last ballot or from cron, whichever is first.
create or replace function public.announce_match_award(p_event_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.match_award_polls;
  winner_user uuid;
begin
  select * into p from public.match_award_polls where event_id = p_event_id for update;
  if p.event_id is null or p.result_announced_at is not null or p.closes_at > now() then
    return;
  end if;
  p.winner_participant_id := public.match_award_winner(p_event_id);
  update public.match_award_polls
    set winner_participant_id = p.winner_participant_id, result_announced_at = now()
    where event_id = p_event_id;
  select user_id into winner_user from public.match_award_candidates
    where event_id = p_event_id and participant_id = p.winner_participant_id;
  if winner_user is not null then
    insert into public.push_outbox(user_id, type, event_id)
      values (winner_user, 'match_award_won', p_event_id)
      on conflict do nothing;
  end if;
  insert into public.push_outbox(user_id, type, event_id)
    select v.user_id, 'match_award_result', p_event_id from public.match_award_voters v
    join public.events e on e.id = v.event_id
    where v.event_id = p_event_id and e.cancelled_at is null
      and v.user_id is distinct from winner_user
      and public.is_workspace_member(e.workspace_id, v.user_id)
    on conflict do nothing;
end $$;

create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  players jsonb;
  total integer;
  voters integer;
  winner uuid;
  cheers jsonb;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now() - interval '5 minutes'
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if closed then
    winner := coalesce(p.winner_participant_id, public.match_award_winner(e.id));
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', ch.user_id, 'name', coalesce(u.name, 'لاعب'), 'avatarURL', u.avatar_url,
      'emoji', ch.emoji, 'note', ch.note, 'updatedAt', ch.updated_at
    ) order by ch.updated_at desc), '[]'::jsonb) into cheers
    from public.match_award_cheers ch
    left join public.users u on u.user_id = ch.user_id
    where ch.event_id = e.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url, 'regionId', c.region_id,
    'votes', case when closed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when closed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'canCheer', closed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;

drop function public.nominate_match_award(uuid, uuid[]);
create or replace function public.nominate_match_award(
  p_event_id uuid, p_participant_ids uuid[], p_region_ids text[] default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.events; uid uuid := auth.uid(); existing uuid[]; requested uuid[];
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  -- Serialize nominations, retries and voting against the same event.
  select * into e from public.events where id=p_event_id for update;
  if e.id is null or not public.is_workspace_owner(e.workspace_id,uid) then
    raise exception 'Only the organizer can nominate';
  end if;
  if e.cancelled_at is not null or e.published_at is null then raise exception 'Event unavailable'; end if;
  if cardinality(p_participant_ids) is distinct from 3 or
    (select count(distinct x) from unnest(p_participant_ids) x) <> 3 then
    raise exception 'Choose exactly three different players';
  end if;
  if p_region_ids is not null and cardinality(p_region_ids) <> 3 then
    raise exception 'Give one region per nominee';
  end if;
  select array_agg(x order by x) into requested from unnest(p_participant_ids) x;
  select array_agg(participant_id order by participant_id) into existing
    from public.match_award_candidates where event_id=e.id;
  if existing is not null then
    if existing = requested then return public.get_match_award(e.id); end if;
    raise exception 'Nominations are already published';
  end if;
  if coalesce(e.end_date,e.start_date) > now()-interval '5 minutes'
    or coalesce(e.end_date,e.start_date) < now()-interval '48 hours'
    or coalesce(e.end_date,e.start_date) < (select enabled_at from public.match_award_settings) then
    raise exception 'Nomination window is closed';
  end if;
  if (select count(*) from public.event_participants where event_id=e.id
    and id=any(p_participant_ids) and payment_status in ('pending','confirmed')) <> 3 then
    raise exception 'Nominees must hold seats in this event';
  end if;
  insert into public.match_award_polls(event_id) values(e.id);
  insert into public.match_award_candidates(event_id,participant_id,user_id,name,position,portrait_url,avatar_url,region_id,ordinal)
    select e.id,ep.id,ep.user_id,coalesce(u.name,ep.guest_name,'لاعب'),coalesce(u.postion,''),
      u.player_card_url,u.avatar_url,nullif(p_region_ids[ids.n],''),ids.n
    from unnest(p_participant_ids) with ordinality ids(id,n)
    join public.event_participants ep on ep.id=ids.id
    left join public.users u on u.user_id=ep.user_id;
  insert into public.match_award_voters(event_id,user_id)
    select distinct e.id,user_id from public.event_participants
    where event_id=e.id and user_id is not null and payment_status in ('pending','confirmed');
  insert into public.push_outbox(user_id,type,event_id)
    select user_id,'match_award_vote',e.id from public.match_award_voters where event_id=e.id
    on conflict do nothing;
  return public.get_match_award(e.id);
end $$;

create or replace function public.vote_match_award(p_event_id uuid,p_participant_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.events; uid uuid := auth.uid(); p public.match_award_polls;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id=p_event_id for update;
  if e.id is null or not public.is_workspace_member(e.workspace_id,uid) then raise exception 'Not a workspace member'; end if;
  select * into p from public.match_award_polls where event_id=e.id;
  if e.cancelled_at is not null or e.published_at is null or p.event_id is null or clock_timestamp() >= p.closes_at then raise exception 'Voting is closed'; end if;
  if not exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid) then
    raise exception 'Only registered players can vote';
  end if;
  if not exists(select 1 from public.match_award_candidates where event_id=e.id and participant_id=p_participant_id) then
    raise exception 'Choose a nominated player';
  end if;
  -- One account, one vote. A nominee may vote too, including for themselves.
  -- clock_timestamp, not now(): the tie-break orders ballots, even within one transaction.
  insert into public.match_award_votes(event_id,user_id,participant_id,updated_at)
    values(e.id,uid,p_participant_id,clock_timestamp())
    on conflict(event_id,user_id) do update set participant_id=excluded.participant_id,updated_at=clock_timestamp();
  -- The last ballot closes the poll; nobody waits out the hour for nothing.
  if (select count(*) from public.match_award_votes where event_id=e.id)
    >= (select count(*) from public.match_award_voters where event_id=e.id) then
    update public.match_award_polls set closes_at=now() where event_id=e.id;
    perform public.announce_match_award(e.id);
  end if;
  return public.get_match_award(e.id);
end $$;

-- Null emoji and empty note takes the cheer down.
create or replace function public.cheer_match_award(p_event_id uuid, p_emoji text, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  uid uuid := auth.uid();
  p public.match_award_polls;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  winner_user uuid;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id=p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id,uid) then raise exception 'Not a workspace member'; end if;
  select * into p from public.match_award_polls where event_id=e.id;
  if e.cancelled_at is not null or p.event_id is null or p.closes_at > now()
    or p.closes_at < now() - interval '3 days'
    or coalesce(p.winner_participant_id, public.match_award_winner(e.id)) is null then
    raise exception 'Cheering is closed';
  end if;
  if char_length(v_note) > 60 then raise exception 'A cheer is at most 60 characters'; end if;
  if p_emoji is null and v_note is null then
    delete from public.match_award_cheers where event_id=e.id and user_id=uid;
    return public.get_match_award(e.id);
  end if;
  insert into public.match_award_cheers(event_id,user_id,emoji,note)
    values(e.id,uid,p_emoji,v_note)
    on conflict(event_id,user_id) do update
      set emoji=excluded.emoji, note=excluded.note, updated_at=now();
  -- A burst of cheers is one notification every ten minutes.
  select user_id into winner_user from public.match_award_candidates
    where event_id=e.id and participant_id=coalesce(p.winner_participant_id, public.match_award_winner(e.id));
  if winner_user is not null and winner_user <> uid and not exists(
    select 1 from public.push_outbox where user_id=winner_user and event_id=e.id
      and type='match_award_cheered' and created_at > now() - interval '10 minutes') then
    insert into public.push_outbox(user_id,type,event_id) values(winner_user,'match_award_cheered',e.id);
  end if;
  return public.get_match_award(e.id);
end $$;

create or replace function public.enqueue_match_award_notifications()
returns void language plpgsql security definer set search_path = public as $$
declare poll record;
begin
  insert into public.push_outbox(user_id,type,event_id)
    select w.owner_id,'match_award_nominate',e.id from public.events e
    join public.workspaces w on w.id=e.workspace_id
    where e.published_at is not null and e.cancelled_at is null
      and coalesce(e.end_date,e.start_date) between greatest(now()-interval '48 hours',
        (select enabled_at from public.match_award_settings)) and now()-interval '5 minutes'
      and not exists(select 1 from public.match_award_polls where event_id=e.id)
      and not exists(select 1 from public.push_outbox where event_id=e.id and type='match_award_nominate' and user_id=w.owner_id)
      and (select count(*) from public.event_participants ep where ep.event_id=e.id
        and ep.payment_status in ('pending','confirmed')) >= 3
    on conflict do nothing;
  for poll in select event_id from public.match_award_polls
    where closes_at <= now() and result_announced_at is null for update skip locked
  loop
    perform public.announce_match_award(poll.event_id);
  end loop;
end $$;

revoke all on function public.match_award_winner(uuid), public.announce_match_award(uuid),
  public.nominate_match_award(uuid,uuid[],text[]), public.cheer_match_award(uuid,text,text)
  from public, anon, authenticated;
grant execute on function public.nominate_match_award(uuid,uuid[],text[]),
  public.cheer_match_award(uuid,text,text) to authenticated;
notify pgrst, 'reload schema';

-- ===== 20261017100000_volleyball_ratings =====
-- Volleyball positions and ratings, next to football's.
--
-- A player has one position per sport. Football keeps living in
-- users.postion, which every roster and the football ratings already read;
-- other sports live in user_sports. A row there with a null position means
-- "I play this", added from the profile before choosing where.
--
-- Volleyball ratings mirror player_ratings column for column: six attributes,
-- one row per (workspace, rater, player), RPC-only. A workspace has a single
-- sport, so player_rating_changes is shared: its key never collides.

create table public.user_sports (
  user_id uuid not null references auth.users(id) on delete cascade,
  sport public.sport not null,
  position text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, sport)
);
alter table public.user_sports enable row level security;
revoke all on public.user_sports from public, anon, authenticated;

-- The stored values are Arabic, like football's. The app shows them through
-- its own titles.
create or replace function public.sport_positions(p_sport public.sport)
returns text[]
language sql
immutable
set search_path = public
as $$
  select case p_sport
    when 'soccer' then array['حارس', 'دفاع', 'وسط', 'هجوم']
    when 'volleyball' then array['معدّ', 'مستقبل', 'ضارب يسار', 'ضارب يمين', 'صادّ', 'ليبرو']
    else array[]::text[]
  end;
$$;

-- --------------------------------------------------------------------------
-- My sports.
-- --------------------------------------------------------------------------

create or replace function public.get_my_sports()
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  return coalesce((
    select json_agg(json_build_object('sport', s.sport, 'position', s.position) order by s.created_at)
    from (
      select sport,
        case when sport = 'soccer'
          then nullif(trim((select postion from public.users where user_id = v_uid)), '')
          else position end as position,
        created_at
      from public.user_sports where user_id = v_uid
    ) s
  ), '[]'::json);
end;
$$;

-- Null position adds the sport without choosing yet. Football writes through
-- to users.postion so everything that already reads it keeps working.
create or replace function public.set_my_sport_position(p_sport public.sport, p_position text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_position text := nullif(trim(coalesce(p_position, '')), '');
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if cardinality(public.sport_positions(p_sport)) = 0 then
    raise exception 'Sport has no positions';
  end if;
  if v_position is not null and not v_position = any(public.sport_positions(p_sport)) then
    raise exception 'Unknown position for this sport';
  end if;
  insert into public.user_sports(user_id, sport, position)
  values (v_uid, p_sport, case when p_sport = 'soccer' then null else v_position end)
  on conflict (user_id, sport) do update
    set position = coalesce(excluded.position, user_sports.position), updated_at = now();
  if p_sport = 'soccer' and v_position is not null then
    update public.users set postion = v_position where user_id = v_uid;
  end if;
  return public.get_my_sports();
end;
$$;

create or replace function public.remove_my_sport(p_sport public.sport)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  delete from public.user_sports where user_id = v_uid and sport = p_sport;
  return public.get_my_sports();
end;
$$;

-- Football has kept its position on the profile all along; it is a sport the
-- player already plays.
insert into public.user_sports(user_id, sport)
select user_id, 'soccer' from public.users where trim(coalesce(postion, '')) <> ''
on conflict do nothing;

-- --------------------------------------------------------------------------
-- Volleyball ratings.
-- --------------------------------------------------------------------------

create table public.volleyball_ratings (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  rater_id uuid not null references auth.users(id) on delete cascade,
  ratee_id uuid not null references auth.users(id) on delete cascade,
  receiving smallint not null check (receiving between 0 and 100),
  setting smallint not null check (setting between 0 and 100),
  attacking smallint not null check (attacking between 0 and 100),
  blocking smallint not null check (blocking between 0 and 100),
  serving smallint not null check (serving between 0 and 100),
  awareness smallint not null check (awareness between 0 and 100),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (workspace_id, rater_id, ratee_id),
  check (rater_id <> ratee_id)
);
create index volleyball_ratings_ratee on public.volleyball_ratings(workspace_id, ratee_id);
alter table public.volleyball_ratings enable row level security;
revoke all on public.volleyball_ratings from public, anon, authenticated;

-- The same shape as football: the position's own skill carries the most,
-- then awareness, then two supporting skills, then the rest. The setter is
-- weighted like the keeper, because the whole game runs through him. The
-- libero breaks the pattern on purpose: the rules forbid him to attack, block
-- or serve, so those three are token weights and reception carries 40.
-- Unknown or blank positions score on the left hitter's set for read-only
-- legacy data; new writes require a real position. The Swift side mirrors
-- this table; the two must be changed together.
create or replace function public.volleyball_rating_overall(
  p_position text,
  p_receiving numeric,
  p_setting numeric,
  p_attacking numeric,
  p_blocking numeric,
  p_serving numeric,
  p_awareness numeric
)
returns integer
language sql
immutable
set search_path = public
as $$
  select case coalesce(nullif(trim(p_position), ''), 'ضارب يسار')
    when 'معدّ' then round(
      p_setting * 0.35 + p_awareness * 0.25 + p_serving * 0.15
      + p_receiving * 0.10 + p_blocking * 0.10 + p_attacking * 0.05
    )
    when 'مستقبل' then round(
      p_receiving * 0.30 + p_awareness * 0.20 + p_attacking * 0.15
      + p_serving * 0.15 + p_blocking * 0.10 + p_setting * 0.10
    )
    when 'ضارب يمين' then round(
      p_attacking * 0.30 + p_awareness * 0.20 + p_blocking * 0.15
      + p_serving * 0.15 + p_receiving * 0.10 + p_setting * 0.10
    )
    when 'صادّ' then round(
      p_blocking * 0.30 + p_awareness * 0.20 + p_attacking * 0.15
      + p_serving * 0.15 + p_receiving * 0.10 + p_setting * 0.10
    )
    when 'ليبرو' then round(
      p_receiving * 0.40 + p_awareness * 0.25 + p_setting * 0.20
      + p_attacking * 0.05 + p_blocking * 0.05 + p_serving * 0.05
    )
    else round(
      p_attacking * 0.30 + p_awareness * 0.20 + p_receiving * 0.15
      + p_serving * 0.15 + p_blocking * 0.10 + p_setting * 0.10
    )
  end::integer;
$$;

create or replace function public.volleyball_position(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select position from public.user_sports
    where user_id = p_user_id and sport = 'volleyball'), '');
$$;

create or replace function public.get_volleyball_rating(p_workspace_id uuid, p_user_id uuid)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_mine public.volleyball_ratings;
  v_count integer;
  v_avg record;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    raise exception 'Player is not a workspace member';
  end if;
  v_position := public.volleyball_position(p_user_id);

  select * into v_mine from public.volleyball_ratings
  where workspace_id = p_workspace_id and rater_id = v_uid and ratee_id = p_user_id;
  select count(*) into v_count from public.volleyball_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_count = 0 then
    return json_build_object('sport', 'volleyball', 'position', v_position,
      'has_rated', false, 'ratings_count', 0, 'mine', null, 'average', null);
  end if;

  select avg(receiving) as receiving, avg(setting) as setting, avg(attacking) as attacking,
    avg(blocking) as blocking, avg(serving) as serving, avg(awareness) as awareness,
    round(avg(public.volleyball_rating_overall(
      v_position, receiving, setting, attacking, blocking, serving, awareness
    )))::integer as overall
  into v_avg
  from public.volleyball_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  return json_build_object(
    'sport', 'volleyball',
    'position', v_position,
    'has_rated', v_mine.ratee_id is not null,
    'ratings_count', v_count,
    'mine', case when v_mine.ratee_id is null then null else json_build_object(
        'receiving', v_mine.receiving, 'setting', v_mine.setting,
        'attacking', v_mine.attacking, 'blocking', v_mine.blocking,
        'serving', v_mine.serving, 'awareness', v_mine.awareness,
        'overall', public.volleyball_rating_overall(v_position, v_mine.receiving,
          v_mine.setting, v_mine.attacking, v_mine.blocking, v_mine.serving, v_mine.awareness),
        'updated_at', v_mine.updated_at
      ) end,
    'trend', (
      select json_build_object(
        'previous_overall', change.previous_overall,
        'current_overall', change.current_overall,
        'delta', change.current_overall - change.previous_overall,
        'changed_at', change.changed_at)
      from public.player_rating_changes change
      where change.workspace_id = p_workspace_id and change.ratee_id = p_user_id
        and change.position = v_position and change.current_overall = v_avg.overall
    ),
    'average', json_build_object(
      'receiving', round(v_avg.receiving), 'setting', round(v_avg.setting),
      'attacking', round(v_avg.attacking), 'blocking', round(v_avg.blocking),
      'serving', round(v_avg.serving), 'awareness', round(v_avg.awareness),
      'overall', v_avg.overall
    )
  );
end;
$$;

create or replace function public.submit_volleyball_rating(
  p_workspace_id uuid,
  p_user_id uuid,
  p_receiving smallint,
  p_setting smallint,
  p_attacking smallint,
  p_blocking smallint,
  p_serving smallint,
  p_awareness smallint
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_before integer;
  v_after integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if (select sport from public.workspaces where id = p_workspace_id) <> 'volleyball' then
    raise exception 'Not a volleyball workspace';
  end if;
  if p_user_id = v_uid then return json_build_object('status', 'is_self'); end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    return json_build_object('status', 'not_a_member');
  end if;
  select position into v_position from public.user_sports
  where user_id = p_user_id and sport = 'volleyball' for share;
  if v_position is null or not v_position = any(public.sport_positions('volleyball')) then
    return json_build_object('status', 'position_required');
  end if;
  if num_nonnulls(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) <> 6
     or least(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) < 0
     or greatest(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) > 100 then
    return json_build_object('status', 'out_of_range');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_workspace_id::text || ':' || p_user_id::text, 917));
  select round(avg(public.volleyball_rating_overall(
    v_position, receiving, setting, attacking, blocking, serving, awareness)))::integer
  into v_before
  from public.volleyball_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  insert into public.volleyball_ratings (workspace_id, rater_id, ratee_id,
    receiving, setting, attacking, blocking, serving, awareness)
  values (p_workspace_id, v_uid, p_user_id,
    p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness)
  on conflict (workspace_id, rater_id, ratee_id) do update
  set receiving = excluded.receiving, setting = excluded.setting,
      attacking = excluded.attacking, blocking = excluded.blocking,
      serving = excluded.serving, awareness = excluded.awareness, updated_at = now()
  where (volleyball_ratings.receiving, volleyball_ratings.setting, volleyball_ratings.attacking,
         volleyball_ratings.blocking, volleyball_ratings.serving, volleyball_ratings.awareness)
    is distinct from
        (excluded.receiving, excluded.setting, excluded.attacking,
         excluded.blocking, excluded.serving, excluded.awareness);

  select round(avg(public.volleyball_rating_overall(
    v_position, receiving, setting, attacking, blocking, serving, awareness)))::integer
  into v_after
  from public.volleyball_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_before is not null and v_before <> v_after then
    insert into public.player_rating_changes
      (workspace_id, ratee_id, position, previous_overall, current_overall, changed_at)
    values (p_workspace_id, p_user_id, v_position, v_before, v_after, clock_timestamp())
    on conflict (workspace_id, ratee_id) do update
    set position = excluded.position, previous_overall = excluded.previous_overall,
        current_overall = excluded.current_overall, changed_at = excluded.changed_at;
  end if;

  return json_build_object('status', 'saved',
    'rating', public.get_volleyball_rating(p_workspace_id, p_user_id));
end;
$$;

revoke execute on function public.sport_positions(public.sport),
  public.volleyball_rating_overall(text, numeric, numeric, numeric, numeric, numeric, numeric),
  public.volleyball_position(uuid),
  public.get_my_sports(), public.set_my_sport_position(public.sport, text),
  public.remove_my_sport(public.sport),
  public.get_volleyball_rating(uuid, uuid),
  public.submit_volleyball_rating(uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint)
  from public, anon;
revoke execute on function public.volleyball_position(uuid) from authenticated;
grant execute on function public.get_my_sports(), public.set_my_sport_position(public.sport, text),
  public.remove_my_sport(public.sport),
  public.get_volleyball_rating(uuid, uuid),
  public.submit_volleyball_rating(uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint)
  to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261109100000_pick_players =====
-- Picking players for a new event.
--
-- The last step of "تمرين جديد" lets an organizer seat people from their own
-- groups, or anyone who played in an event they ran. Spec:
-- docs/superpowers/specs/2026-11-09-new-event-pick-players-design.md

-- What the organizer can pick from: their own groups (with the members other
-- than themselves) and every app user who has played in one of their events.
-- Name-only guests have no account and never appear.
create or replace function public.get_my_pick_sources()
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not authorized';
  end if;

  return json_build_object(
    'groups', coalesce((
      select json_agg(g order by g.last_played_at desc nulls last, g.name)
      from (
        select
          w.id as workspace_id,
          w.name,
          (select max(e.start_date)
             from events e
            where e.workspace_id = w.id
              and e.start_date < now()
              and e.cancelled_at is null) as last_played_at,
          (select json_agg(json_build_object(
                    'user_id', u.user_id, 'name', u.name, 'avatar_url', u.avatar_url)
                  order by u.name)
             from workspace_members wm
             join users u on u.user_id = wm.user_id
            where wm.workspace_id = w.id
              and wm.user_id <> v_uid) as members
        from workspaces w
        where w.owner_id = v_uid
      ) g
      where g.members is not null
    ), '[]'::json),
    'past_players', coalesce((
      select json_agg(json_build_object(
               'user_id', u.user_id, 'name', u.name, 'avatar_url', u.avatar_url)
             order by u.name)
      from users u
      where u.user_id <> v_uid
        and exists (
          select 1
          from event_participants ep
          join events e on e.id = ep.event_id
          join workspaces w on w.id = e.workspace_id
          where ep.user_id = u.user_id
            and w.owner_id = v_uid
        )
    ), '[]'::json)
  );
end;
$$;

revoke execute on function public.get_my_pick_sources() from public, anon;
grant execute on function public.get_my_pick_sources() to authenticated;

-- Makes the picked players members of the workspace, creates the event
-- exactly as create_event does (which invites every member), and tells each
-- picked player who added them. They are not seated: each one registers
-- themselves, so seats, approval and the unpaid-debt rule all apply as usual.
-- One transaction: either all of it happens or none of it does.
create or replace function public.create_event_with_players(
  p_creator_id uuid,
  p_workspace_id uuid,
  p_name text,
  p_location text default '',
  p_description text default '',
  p_start_date timestamptz default now(),
  p_end_date timestamptz default null,
  p_image_url text default null,
  p_max_participants int default null,
  p_total_price int default 0,
  p_price_per_person decimal default 0,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_recurrence text default 'none',
  p_payment_method_id uuid default null,
  p_payment_method_ids uuid[] default null,
  p_capacity_policy text default 'waitlist',
  p_player_ids uuid[] default null
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_ids uuid[];
  v_stranger uuid;
  v_result json;
  v_event public.events;
begin
  if v_uid is null
     or p_creator_id is distinct from v_uid
     or not public.is_workspace_owner(p_workspace_id, v_uid) then
    raise exception 'Not authorized';
  end if;

  -- The organizer is never one of their own picked players.
  v_ids := array(
    select distinct x from unnest(coalesce(p_player_ids, '{}'::uuid[])) as x
    where x is not null and x <> v_uid
  );
  if cardinality(v_ids) = 0 then
    raise exception 'No players to add';
  end if;

  -- Only people the organizer already plays with: members of one of their
  -- groups, or players from one of their events.
  select x into v_stranger
  from unnest(v_ids) as x
  where not exists (
          select 1 from workspace_members wm
          join workspaces w on w.id = wm.workspace_id
          where wm.user_id = x and w.owner_id = v_uid)
    and not exists (
          select 1 from event_participants ep
          join events e on e.id = ep.event_id
          join workspaces w on w.id = e.workspace_id
          where ep.user_id = x and w.owner_id = v_uid)
  limit 1;
  if v_stranger is not null then
    raise exception using
      message = 'لا يمكن إضافة هذا اللاعب',
      hint = 'player_not_pickable';
  end if;

  -- Members first, so create_event invites them along with everyone else.
  insert into workspace_members (workspace_id, user_id)
  select p_workspace_id, x from unnest(v_ids) as x
  on conflict do nothing;

  -- Picked players get "added you", not also the usual "new event" push.
  perform set_config('tamrin.picked_players', array_to_string(v_ids, ','), true);

  v_result := public.create_event(
    p_creator_id => p_creator_id,
    p_workspace_id => p_workspace_id,
    p_name => p_name,
    p_location => p_location,
    p_description => p_description,
    p_start_date => p_start_date,
    p_end_date => p_end_date,
    p_image_url => p_image_url,
    p_max_participants => p_max_participants,
    p_total_price => p_total_price,
    p_price_per_person => p_price_per_person,
    p_latitude => p_latitude,
    p_longitude => p_longitude,
    p_recurrence => p_recurrence,
    p_payment_method_id => p_payment_method_id,
    p_payment_method_ids => p_payment_method_ids,
    p_capacity_policy => p_capacity_policy
  );
  select * into v_event from events where id = (v_result->>'id')::uuid;

  insert into push_outbox (user_id, type, event_id, actor_id)
  select x, 'added_to_event', v_event.id, v_uid
  from unnest(v_ids) as x;

  perform set_config('tamrin.picked_players', '', true);

  return v_result;
end;
$$;

revoke execute on function public.create_event_with_players(
  uuid, uuid, text, text, text, timestamptz, timestamptz, text, int, int,
  decimal, double precision, double precision, text, uuid, uuid[], text, uuid[]
) from public, anon;
grant execute on function public.create_event_with_players(
  uuid, uuid, text, text, text, timestamptz, timestamptz, text, int, int,
  decimal, double precision, double precision, text, uuid, uuid[], text, uuid[]
) to authenticated;

-- Drops the "new event" push for players being added in the same
-- transaction; they get "added_to_event" instead.
create or replace function public.skip_invite_for_picked_players()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.type in ('event_invited', 'event_opened')
     and new.user_id::text = any(
       string_to_array(nullif(current_setting('tamrin.picked_players', true), ''), ',')) then
    return null;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_skip_invite_for_picked_players on public.push_outbox;
create trigger trg_skip_invite_for_picked_players
  before insert on public.push_outbox
  for each row
  execute function public.skip_invite_for_picked_players();

-- ===== 20261203100000_match_award_opens_at_the_end =====
-- Man of the match opens the moment the match ends, not five minutes later.
--
-- The wait was in four places: reading the award, nominating, the organizer's
-- list, and the reminder push. Each function below is the one from
-- 20261016100000 (20260914100000 for get_my_match_awards) with only that wait
-- removed. The reminder still rides the once-a-minute job, so it lands within
-- a minute of the end.

create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  players jsonb;
  total integer;
  voters integer;
  winner uuid;
  cheers jsonb;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now()
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if closed then
    winner := coalesce(p.winner_participant_id, public.match_award_winner(e.id));
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', ch.user_id, 'name', coalesce(u.name, 'لاعب'), 'avatarURL', u.avatar_url,
      'emoji', ch.emoji, 'note', ch.note, 'updatedAt', ch.updated_at
    ) order by ch.updated_at desc), '[]'::jsonb) into cheers
    from public.match_award_cheers ch
    left join public.users u on u.user_id = ch.user_id
    where ch.event_id = e.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url, 'regionId', c.region_id,
    'votes', case when closed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when closed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'canCheer', closed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;

create or replace function public.nominate_match_award(
  p_event_id uuid, p_participant_ids uuid[], p_region_ids text[] default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.events; uid uuid := auth.uid(); existing uuid[]; requested uuid[];
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  -- Serialize nominations, retries and voting against the same event.
  select * into e from public.events where id=p_event_id for update;
  if e.id is null or not public.is_workspace_owner(e.workspace_id,uid) then
    raise exception 'Only the organizer can nominate';
  end if;
  if e.cancelled_at is not null or e.published_at is null then raise exception 'Event unavailable'; end if;
  if cardinality(p_participant_ids) is distinct from 3 or
    (select count(distinct x) from unnest(p_participant_ids) x) <> 3 then
    raise exception 'Choose exactly three different players';
  end if;
  if p_region_ids is not null and cardinality(p_region_ids) <> 3 then
    raise exception 'Give one region per nominee';
  end if;
  select array_agg(x order by x) into requested from unnest(p_participant_ids) x;
  select array_agg(participant_id order by participant_id) into existing
    from public.match_award_candidates where event_id=e.id;
  if existing is not null then
    if existing = requested then return public.get_match_award(e.id); end if;
    raise exception 'Nominations are already published';
  end if;
  if coalesce(e.end_date,e.start_date) > now()
    or coalesce(e.end_date,e.start_date) < now()-interval '48 hours'
    or coalesce(e.end_date,e.start_date) < (select enabled_at from public.match_award_settings) then
    raise exception 'Nomination window is closed';
  end if;
  if (select count(*) from public.event_participants where event_id=e.id
    and id=any(p_participant_ids) and payment_status in ('pending','confirmed')) <> 3 then
    raise exception 'Nominees must hold seats in this event';
  end if;
  insert into public.match_award_polls(event_id) values(e.id);
  insert into public.match_award_candidates(event_id,participant_id,user_id,name,position,portrait_url,avatar_url,region_id,ordinal)
    select e.id,ep.id,ep.user_id,coalesce(u.name,ep.guest_name,'لاعب'),coalesce(u.postion,''),
      u.player_card_url,u.avatar_url,nullif(p_region_ids[ids.n],''),ids.n
    from unnest(p_participant_ids) with ordinality ids(id,n)
    join public.event_participants ep on ep.id=ids.id
    left join public.users u on u.user_id=ep.user_id;
  insert into public.match_award_voters(event_id,user_id)
    select distinct e.id,user_id from public.event_participants
    where event_id=e.id and user_id is not null and payment_status in ('pending','confirmed');
  insert into public.push_outbox(user_id,type,event_id)
    select user_id,'match_award_vote',e.id from public.match_award_voters where event_id=e.id
    on conflict do nothing;
  return public.get_match_award(e.id);
end $$;

create or replace function public.get_my_match_awards()
returns jsonb language plpgsql security definer set search_path = public as $$
declare result jsonb := '[]'; item jsonb; e record;
begin
  if auth.uid() is null then raise exception 'Not authenticated'; end if;
  for e in
    select ev.id from public.events ev
    left join public.match_award_polls p on p.event_id=ev.id
    where public.is_workspace_member(ev.workspace_id,auth.uid())
      and ev.cancelled_at is null and ev.published_at is not null
      and ((p.event_id is null and public.is_workspace_owner(ev.workspace_id,auth.uid())
        and coalesce(ev.end_date,ev.start_date) between greatest(now()-interval '48 hours',
          (select enabled_at from public.match_award_settings)) and now())
      or (p.closes_at > now()-interval '24 hours' and
        (public.is_workspace_owner(ev.workspace_id,auth.uid()) or exists(
          select 1 from public.match_award_voters v where v.event_id=ev.id and v.user_id=auth.uid()))))
    order by coalesce(p.opened_at,ev.end_date,ev.start_date) desc limit 20
  loop
    item := public.get_match_award(e.id);
    if item->>'status' <> 'unavailable' and
      (item->>'status' <> 'nomination' or (item->>'canNominate')::boolean) then
      result := result || jsonb_build_array(item);
    end if;
  end loop;
  return result;
end $$;

create or replace function public.enqueue_match_award_notifications()
returns void language plpgsql security definer set search_path = public as $$
declare poll record;
begin
  insert into public.push_outbox(user_id,type,event_id)
    select w.owner_id,'match_award_nominate',e.id from public.events e
    join public.workspaces w on w.id=e.workspace_id
    where e.published_at is not null and e.cancelled_at is null
      and coalesce(e.end_date,e.start_date) between greatest(now()-interval '48 hours',
        (select enabled_at from public.match_award_settings)) and now()
      and not exists(select 1 from public.match_award_polls where event_id=e.id)
      and not exists(select 1 from public.push_outbox where event_id=e.id and type='match_award_nominate' and user_id=w.owner_id)
      and (select count(*) from public.event_participants ep where ep.event_id=e.id
        and ep.payment_status in ('pending','confirmed')) >= 3
    on conflict do nothing;
  for poll in select event_id from public.match_award_polls
    where closes_at <= now() and result_announced_at is null for update skip locked
  loop
    perform public.announce_match_award(poll.event_id);
  end loop;
end $$;

-- ===== 20261209100000_player_portraits =====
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

-- ===== 20261209100500_player_portrait_buckets =====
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

-- ===== 20261209110000_match_award_portraits =====
-- Man of the match: the winner's OpenAI image, and an "announcing" state that
-- holds the result until it is ready (at most three minutes).
--
-- announce_match_award and get_match_award are re-issued whole: the bodies are
-- those of 20261016100000_match_award_walkout.sql and
-- 20261203100000_match_award_opens_at_the_end.sql with only the marked
-- additions. Push enqueueing is unchanged.

-- Calls the player-portrait Edge Function for an award job. Like post_refund:
-- the URL and shared secret live in the vault, and with no URL (local stacks,
-- CI) it returns quietly and the job stays running until the reveal timeout.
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

create or replace function public.announce_match_award(p_event_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.match_award_polls;
  winner_user uuid;
  award_job uuid;
begin
  select * into p from public.match_award_polls where event_id = p_event_id for update;
  if p.event_id is null or p.result_announced_at is not null or p.closes_at > now() then
    return;
  end if;
  p.winner_participant_id := public.match_award_winner(p_event_id);
  update public.match_award_polls
    set winner_participant_id = p.winner_participant_id, result_announced_at = now()
    where event_id = p_event_id;
  select user_id into winner_user from public.match_award_candidates
    where event_id = p_event_id and participant_id = p.winner_participant_id;
  if winner_user is not null then
    insert into public.push_outbox(user_id, type, event_id)
      values (winner_user, 'match_award_won', p_event_id)
      on conflict do nothing;
    -- The winner's man-of-the-match image, made from his card before the
    -- result is shown (get_match_award holds it as 'announcing' meanwhile).
    -- No card, no image: a guest or a player without one shows at once.
    insert into public.player_portrait_jobs(user_id, kind, event_id, source_url)
      select winner_user, 'award', p_event_id, coalesce(u.player_card_url, c.portrait_url)
      from public.match_award_candidates c
      left join public.users u on u.user_id = c.user_id
      where c.event_id = p_event_id and c.participant_id = p.winner_participant_id
        and coalesce(u.player_card_url, c.portrait_url) is not null
      limit 1
      on conflict do nothing
      returning id into award_job;
    if award_job is not null then
      perform public.post_player_portrait(award_job);
    end if;
  end if;
  insert into public.push_outbox(user_id, type, event_id)
    select v.user_id, 'match_award_result', p_event_id from public.match_award_voters v
    join public.events e on e.id = v.event_id
    where v.event_id = p_event_id and e.cancelled_at is null
      and v.user_id is distinct from winner_user
      and public.is_workspace_member(e.workspace_id, v.user_id)
    on conflict do nothing;
end $$;


create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  announcing boolean := false;
  revealed boolean;
  award public.player_portrait_jobs;
  players jsonb;
  total integer;
  voters integer;
  winner uuid;
  cheers jsonb;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now()
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  -- Closed is not yet revealed: the result waits for announce_match_award
  -- (the minute job) and, for up to three minutes after it, for the winner's
  -- man-of-the-match image, so nobody spends their one walkout without it.
  if closed then
    select * into award from public.player_portrait_jobs
      where event_id = e.id and kind = 'award';
    announcing := p.result_announced_at is null
      or (coalesce(award.status = 'running', false)
          and now() < p.result_announced_at + interval '3 minutes');
  end if;
  revealed := closed and not announcing;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if revealed then
    winner := coalesce(p.winner_participant_id, public.match_award_winner(e.id));
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', ch.user_id, 'name', coalesce(u.name, 'لاعب'), 'avatarURL', u.avatar_url,
      'emoji', ch.emoji, 'note', ch.note, 'updatedAt', ch.updated_at
    ) order by ch.updated_at desc), '[]'::jsonb) into cheers
    from public.match_award_cheers ch
    left join public.users u on u.user_id = ch.user_id
    where ch.event_id = e.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url, 'regionId', c.region_id,
    'votes', case when revealed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when announcing then 'announcing' when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when revealed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'winnerAwardImageURL', case when revealed and award.status = 'done' then award.result_path end,
    'canCheer', revealed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;


notify pgrst, 'reload schema';

-- ===== 20261215100000_player_hometowns =====
-- Hometowns: a player says where he is from on his own profile (a village,
-- a town, a neighbourhood), and the man-of-the-match walkout lands on it.
-- Until now the organizer tagged each nominee with a region; that tag is now
-- taken from the nominee's profile when the candidates are written.
--
-- get_match_award is re-issued whole: the body is that of
-- 20261209110000_match_award_portraits.sql with only the marked addition.

alter table public.users
  add column if not exists hometown_name text check (char_length(hometown_name) between 1 and 80),
  add column if not exists hometown_lat double precision check (hometown_lat between -90 and 90),
  add column if not exists hometown_lng double precision check (hometown_lng between -180 and 180),
  add column if not exists hometown_region_id text check (hometown_region_id in (
    'sa-01','sa-02','sa-03','sa-04','sa-05','sa-06','sa-07',
    'sa-08','sa-09','sa-10','sa-11','sa-12','sa-14'));

alter table public.match_award_candidates
  add column if not exists hometown_name text,
  add column if not exists hometown_lat double precision,
  add column if not exists hometown_lng double precision;

-- nominate_match_award inserts the candidates; this copies each one's place
-- from his profile at that moment, so a later edit doesn't move a past walkout.
-- A region the organizer still sends (older app versions) wins.
create or replace function public.match_award_candidate_hometown()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.user_id is not null then
    select u.hometown_name, u.hometown_lat, u.hometown_lng,
           coalesce(new.region_id, u.hometown_region_id)
      into new.hometown_name, new.hometown_lat, new.hometown_lng, new.region_id
      from public.users u where u.user_id = new.user_id;
  end if;
  return new;
end $$;

revoke all on function public.match_award_candidate_hometown() from public, anon, authenticated;

drop trigger if exists match_award_candidate_hometown on public.match_award_candidates;
create trigger match_award_candidate_hometown
  before insert on public.match_award_candidates
  for each row execute function public.match_award_candidate_hometown();


create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  announcing boolean := false;
  revealed boolean;
  award public.player_portrait_jobs;
  players jsonb;
  total integer;
  voters integer;
  winner uuid;
  cheers jsonb;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now()
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  -- Closed is not yet revealed: the result waits for announce_match_award
  -- (the minute job) and, for up to three minutes after it, for the winner's
  -- man-of-the-match image, so nobody spends their one walkout without it.
  if closed then
    select * into award from public.player_portrait_jobs
      where event_id = e.id and kind = 'award';
    announcing := p.result_announced_at is null
      or (coalesce(award.status = 'running', false)
          and now() < p.result_announced_at + interval '3 minutes');
  end if;
  revealed := closed and not announcing;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if revealed then
    winner := coalesce(p.winner_participant_id, public.match_award_winner(e.id));
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', ch.user_id, 'name', coalesce(u.name, 'لاعب'), 'avatarURL', u.avatar_url,
      'emoji', ch.emoji, 'note', ch.note, 'updatedAt', ch.updated_at
    ) order by ch.updated_at desc), '[]'::jsonb) into cheers
    from public.match_award_cheers ch
    left join public.users u on u.user_id = ch.user_id
    where ch.event_id = e.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url, 'regionId', c.region_id,
    -- added: the place the player put on his profile, for the walkout.
    'hometown', case when c.hometown_name is not null then jsonb_build_object(
      'name', c.hometown_name, 'latitude', c.hometown_lat, 'longitude', c.hometown_lng) end,
    'votes', case when revealed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when announcing then 'announcing' when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when revealed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'winnerAwardImageURL', case when revealed and award.status = 'done' then award.result_path end,
    'canCheer', revealed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;


notify pgrst, 'reload schema';

-- ===== 20261216100000_workspace_join_requests =====
-- Joining a group by its admin's approval.
--
-- Until now an invite link was a key: whoever held it was a member the moment
-- they opened it, and a link forwarded once too often filled a group with
-- people its admin had never heard of. A group can now ask for approval
-- instead. The link then sends a request, and the admin lets the person in or
-- does not.
--
-- The switch is one column on the workspace, open by default, so every group
-- that exists today behaves exactly as it did. It is about membership of the
-- group and nothing else: events.approval_mode (20261002100000) is the other
-- question, who gets a seat in one session, and the two do not read each
-- other. An accepted person becomes a member and registers himself.
--
-- What the admin decides:
--   accept   the person becomes a member, the request row goes, and he is told
--   reject   the row stays as 'declined'. Silent, and it is what stops him
--            asking again through the same link
--   back to  everyone still waiting is let in and told, and the declined rows
--   open     go: an open group has no door to keep shut
--
-- People the admin adds himself (pick_players and anything else that inserts
-- into workspace_members) never meet this. A trigger on that table clears
-- their request, so the list never shows somebody who is already inside.
--
-- Two pushes, both text kinds in push_outbox.type:
--   workspace_join_requested  somebody asked to join  -> the owner, by name
--   workspace_join_accepted   the admin let him in    -> the requester
-- Both carry workspace_id, a new column, for copy that names the group, and
-- event_id when the group has an upcoming session, so the tap has somewhere
-- to land. Their copy lives in supabase/functions/send-push.
--
-- Deploy send-push first. A row of a kind the function has no copy for is
-- recorded failed and never retried.

-- ===========================================================================
-- 1. Schema
-- ===========================================================================

alter table public.workspaces
  add column if not exists join_policy text not null default 'open'
    check (join_policy in ('open', 'approval'));

comment on column public.workspaces.join_policy is
  'Who the invite link lets in: ''open'' makes its holder a member at once, ''approval'' sends the owner a request. Changed only through set_workspace_join_policy.';

create table if not exists public.workspace_join_requests (
  id           uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  status       text not null default 'pending'
                 check (status in ('pending', 'declined')),
  created_at   timestamptz not null default now(),
  -- One row per person per group. It is what makes asking twice harmless,
  -- and what a declined row leans on to stay the answer.
  unique (workspace_id, user_id)
);

comment on table public.workspace_join_requests is
  'People waiting to be let into a group whose join_policy is ''approval''. An accepted request is deleted (the membership is the record); a rejected one stays as ''declined''.';

create index if not exists idx_workspace_join_requests_pending
  on public.workspace_join_requests (workspace_id, created_at)
  where status = 'pending';

alter table public.workspace_join_requests enable row level security;
-- No policies on purpose: a request names somebody who is not a member, and
-- only the owner may read it. Everything goes through the RPCs below.

alter table public.push_outbox
  add column if not exists workspace_id uuid
    references public.workspaces(id) on delete cascade;

comment on column public.push_outbox.workspace_id is
  'The group a push is about, for copy that names it (workspace_join_requested, workspace_join_accepted). Null on every push about an event.';

-- ===========================================================================
-- 2. Helpers
-- ===========================================================================

-- Where a tap on one of the two pushes lands: the group's nearest session
-- that is published, not cancelled and not over. Null when there is none, and
-- the push then opens the app without a destination.
create or replace function public.next_workspace_event_id(p_workspace_id uuid)
returns uuid
language sql
security definer
set search_path = public
stable
as $$
  select e.id
  from public.events e
  where e.workspace_id = p_workspace_id
    and e.published_at is not null
    and e.cancelled_at is null
    and coalesce(e.end_date, e.start_date) > now()
  order by e.start_date asc, e.id asc
  limit 1;
$$;

-- Internal: it answers for any group, so no client may call it. The definer
-- functions below still reach it.
revoke execute on function public.next_workspace_event_id(uuid)
  from public, anon, authenticated;

-- Lets one waiting person in and tells him. The caller has checked that the
-- caller may act. The request row is normally cleared by the membership
-- trigger in section 3, the same way it is for somebody the admin adds by
-- hand.
create or replace function public.admit_workspace_join_request_internal(
  p_workspace_id uuid,
  p_user_id uuid,
  p_actor_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.workspace_members (workspace_id, user_id)
  values (p_workspace_id, p_user_id)
  on conflict (workspace_id, user_id) do nothing;

  -- The trigger runs only when the insert above made a new member. A request
  -- that raced the admin adding the same person by hand belongs to somebody
  -- already inside: no row is inserted, no trigger runs, and without this
  -- the request would come back to the admin's list every time he accepted.
  delete from public.workspace_join_requests
  where workspace_id = p_workspace_id and user_id = p_user_id;

  insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
  values (
    p_user_id,
    'workspace_join_accepted',
    public.next_workspace_event_id(p_workspace_id),
    p_actor_id,
    p_workspace_id
  );
end;
$$;

revoke execute on function public.admit_workspace_join_request_internal(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ===========================================================================
-- 3. A request never outlives its reason
-- ===========================================================================

-- However somebody became a member (accepted, picked by the admin, joined
-- while the group was open), a request of theirs is finished. That includes a
-- declined one: the admin adding him by hand is the admin changing his mind.
create or replace function public.clear_join_request_on_membership()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.workspace_join_requests
  where workspace_id = new.workspace_id and user_id = new.user_id;
  return new;
end;
$$;

drop trigger if exists trg_clear_join_request_on_membership on public.workspace_members;
create trigger trg_clear_join_request_on_membership
  after insert on public.workspace_members
  for each row execute function public.clear_join_request_on_membership();

-- delete_account keeps the auth.users row (20260730100000), so the cascade on
-- user_id never runs for a deleted account. Without this the admin would be
-- left with a request from «عضو محذوف» that accepting would turn into a
-- member nobody can be.
create or replace function public.clear_join_requests_on_account_deletion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.deleted_at is not null and old.deleted_at is null then
    delete from public.workspace_join_requests where user_id = new.user_id;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_clear_join_requests_on_account_deletion on public.users;
create trigger trg_clear_join_requests_on_account_deletion
  after update of deleted_at on public.users
  for each row execute function public.clear_join_requests_on_account_deletion();

-- ===========================================================================
-- 4. The invite link
-- ===========================================================================

-- The same call the link has always made. An open group answers as before.
-- One that asks for approval answers 'requested' or 'declined', and leaves
-- workspace_id out of both: nothing was joined, and a client that was handed
-- an id would go and select a group it cannot read.
create or replace function public.join_workspace(p_code text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  w public.workspaces;
  v_status text;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  select * into w from public.workspaces where invite_code = p_code;
  if w.id is null then raise exception 'Invalid invite link'; end if;

  -- Already inside, or nothing to ask: the link is still a key.
  if w.join_policy = 'open' or public.is_workspace_member(w.id, v_uid) then
    insert into public.workspace_members (workspace_id, user_id)
    values (w.id, v_uid)
    on conflict (workspace_id, user_id) do nothing;

    return json_build_object('status', 'joined', 'workspace_id', w.id, 'name', w.name);
  end if;

  select r.status into v_status
  from public.workspace_join_requests r
  where r.workspace_id = w.id and r.user_id = v_uid;

  -- The admin already said no. The row stays, so the link cannot be used to
  -- ask him the same question until he gives in.
  if v_status = 'declined' then
    return json_build_object('status', 'declined', 'name', w.name);
  end if;

  insert into public.workspace_join_requests (workspace_id, user_id)
  values (w.id, v_uid)
  on conflict (workspace_id, user_id) do nothing;

  -- Only a request that is new tells the admin: opening the link again, or
  -- two taps racing, must not ring his phone twice. The hour is for the same
  -- reason from the other side. Withdrawing and asking again makes a new row
  -- each time, and that must not be a way to ring it as often as one likes.
  if found and not exists (
    select 1 from public.push_outbox p
    where p.type = 'workspace_join_requested'
      and p.workspace_id = w.id
      and p.actor_id = v_uid
      and p.created_at > now() - interval '1 hour'
  ) then
    insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
    values (
      w.owner_id,
      'workspace_join_requested',
      public.next_workspace_event_id(w.id),
      v_uid,
      w.id
    );
  end if;

  return json_build_object('status', 'requested', 'name', w.name);
end;
$$;

revoke execute on function public.join_workspace(text) from public, anon;
grant execute on function public.join_workspace(text) to authenticated;

-- The preview behind the join screen. Two more facts, so the screen can say
-- what the button will do before it is pressed and where an earlier request
-- stands when the link is opened again.
create or replace function public.get_workspace_by_invite(p_code text)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  w public.workspaces;
begin
  select * into w from public.workspaces where invite_code = p_code;
  if w.id is null then raise exception 'Invalid invite link'; end if;

  return json_build_object(
    'id', w.id,
    'name', w.name,
    'owner_name', coalesce((select name from public.users where user_id = w.owner_id), ''),
    'member_count', (select count(*) from public.workspace_members where workspace_id = w.id),
    'is_member', public.is_workspace_member(w.id, auth.uid()),
    'join_policy', w.join_policy,
    'my_request_status', (
      select r.status from public.workspace_join_requests r
      where r.workspace_id = w.id and r.user_id = auth.uid()
    )
  );
end;
$$;

-- Grants left as they were: create or replace keeps them, and the project's
-- default privileges have always let a signed-out caller read this preview
-- (the workspaces design names it callable by anyone). Revoking anon here
-- would break an invite page that previews the group before a login.
grant execute on function public.get_workspace_by_invite(text) to authenticated;

-- Takes back my own request while it is still waiting. A declined row is not
-- mine to remove: deleting it would be a way to ask again.
create or replace function public.withdraw_workspace_join_request(p_workspace_id uuid)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;

  delete from public.workspace_join_requests
  where workspace_id = p_workspace_id
    and user_id = v_uid
    and status = 'pending';

  return json_build_object('status', case when found then 'withdrawn' else 'not_found' end);
end;
$$;

revoke execute on function public.withdraw_workspace_join_request(uuid) from public, anon;
grant execute on function public.withdraw_workspace_join_request(uuid) to authenticated;

-- ===========================================================================
-- 5. What the group says about itself
-- ===========================================================================

-- Every column the function returned before (20260830110000), and two more:
-- the switch, and how many are waiting. The count is the owner's alone and 0
-- for everyone else. It rides on the call Home already makes on launch and on
-- every return to the foreground (get_my_feed embeds this function), which is
-- how the admin's red dot shows without a request of its own.
create or replace function public.get_my_workspaces()
returns json
language sql
security definer
set search_path = public
stable
as $$
  select coalesce(json_agg(row_to_json(t) order by t.created_at asc), '[]'::json)
  from (
    select w.id, w.name, w.owner_id, w.invite_code, w.image_url, w.symbol,
           w.sport, w.color, w.created_at,
           (select count(*) from public.workspace_members m2
             where m2.workspace_id = w.id) as member_count,
           w.join_policy,
           case when w.owner_id = auth.uid() then
             (select count(*) from public.workspace_join_requests r
               where r.workspace_id = w.id and r.status = 'pending')
           else 0 end as pending_join_requests
    from public.workspaces w
    join public.workspace_members m
      on m.workspace_id = w.id and m.user_id = auth.uid()
  ) t;
$$;

-- Grants left as they were (earlier versions only granted authenticated, and
-- create or replace keeps whatever else it had): this reissue adds columns,
-- not restrictions.
grant execute on function public.get_my_workspaces() to authenticated;

-- ===========================================================================
-- 6. The admin's side
-- ===========================================================================

-- Who is waiting, oldest first. The name is the profile's and nothing else:
-- get_workspace falls back to the account's email for a member, but these
-- people are not members, and an address is not the admin's to see.
create or replace function public.get_workspace_join_requests(p_workspace_id uuid)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_owner(p_workspace_id, v_uid) then
    raise exception 'Not authorized to see join requests';
  end if;

  return (
    select coalesce(json_agg(json_build_object(
      'id', r.id,
      'user_id', r.user_id,
      'display_name', nullif(trim(usr.name), ''),
      'avatar_url', usr.avatar_url,
      'player_position', usr.postion,
      'created_at', r.created_at
    ) order by r.created_at asc, r.id asc), '[]'::json)
    from public.workspace_join_requests r
    left join public.users usr on usr.user_id = r.user_id
    where r.workspace_id = p_workspace_id and r.status = 'pending'
  );
end;
$$;

revoke execute on function public.get_workspace_join_requests(uuid) from public, anon;
grant execute on function public.get_workspace_join_requests(uuid) to authenticated;

-- Accept or reject one request. Returns 'accepted', 'declined' or
-- 'not_found'. The last is not an error: the request was answered on another
-- device, withdrawn, or let in by a switch back to open, and the caller only
-- has to read its list again.
create or replace function public.respond_workspace_join_request(
  p_request_id uuid,
  p_accept boolean
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_req public.workspace_join_requests;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if p_accept is null then raise exception 'An answer is required'; end if;

  select * into v_req
  from public.workspace_join_requests
  where id = p_request_id
  for update;

  if v_req.id is null or v_req.status <> 'pending' then
    return json_build_object('status', 'not_found');
  end if;
  if not public.is_workspace_owner(v_req.workspace_id, v_uid) then
    raise exception 'Not authorized to answer join requests';
  end if;

  if p_accept then
    perform public.admit_workspace_join_request_internal(v_req.workspace_id, v_req.user_id, v_uid);
    return json_build_object(
      'status', 'accepted',
      'workspace_id', v_req.workspace_id,
      'user_id', v_req.user_id
    );
  end if;

  -- Silent on purpose: nobody is sent a push to be told no.
  update public.workspace_join_requests
  set status = 'declined'
  where id = v_req.id;

  return json_build_object(
    'status', 'declined',
    'workspace_id', v_req.workspace_id,
    'user_id', v_req.user_id
  );
end;
$$;

revoke execute on function public.respond_workspace_join_request(uuid, boolean) from public, anon;
grant execute on function public.respond_workspace_join_request(uuid, boolean) to authenticated;

-- The switch. Returns the group as saved, with the waiting count beside it.
-- Going back to open answers every open question the same way: whoever is
-- waiting is let in and told, and the declined rows are dropped, because the
-- link is a key again for them as for anybody.
create or replace function public.set_workspace_join_policy(
  p_workspace_id uuid,
  p_policy text
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  w public.workspaces;
  v_req public.workspace_join_requests;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if p_policy is null or p_policy not in ('open', 'approval') then
    raise exception 'Invalid join policy';
  end if;
  if not public.is_workspace_owner(p_workspace_id, v_uid) then
    raise exception 'Not authorized to change who can join';
  end if;

  update public.workspaces
  set join_policy = p_policy
  where id = p_workspace_id
  returning * into w;

  if p_policy = 'open' then
    for v_req in
      select * from public.workspace_join_requests
      where workspace_id = p_workspace_id and status = 'pending'
      order by created_at asc, id asc
    loop
      perform public.admit_workspace_join_request_internal(p_workspace_id, v_req.user_id, v_uid);
    end loop;

    delete from public.workspace_join_requests
    where workspace_id = p_workspace_id;
  end if;

  return to_jsonb(w) || jsonb_build_object(
    'pending_join_requests', (
      select count(*) from public.workspace_join_requests r
      where r.workspace_id = p_workspace_id and r.status = 'pending'
    )
  );
end;
$$;

revoke execute on function public.set_workspace_join_policy(uuid, text) from public, anon;
grant execute on function public.set_workspace_join_policy(uuid, text) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261216110000_reserve_and_reopened_seat_pushes =====
-- The reserve list speaks up, and a full exercise that opens again tells the
-- group.
--
-- Three pushes, all text kinds in push_outbox.type:
--   member_waitlisted  a member took a reserve place      -> the organizer, by name
--   waitlist_left      a member gave a reserve place up   -> the organizer, by name
--   seat_reopened      a seat is free on an exercise that -> everyone in the group
--                      had been announced full               but who left and the organizer
--
-- The first one reverses a recorded decision
-- (docs/superpowers/specs/2026-09-28-registration-pushes-design.md, "Waitlist
-- joins: no push. A waitlist row takes no seat"). It still takes no seat; the
-- organizer asked to see the queue forming anyway.
--
-- Joining is a trigger and leaving is not, on purpose. Three paths insert into
-- event_waitlist (register_event_seat_direct on a full exercise, join_waitlist,
-- the member's own RLS insert) and a fourth added later must not be able to
-- forget, which is the argument 20260827110000 made for seats. A delete says
-- far less: a promotion deletes the row, so does taking a seat, an accepted
-- request and leaving the group. Only the two functions a member withdraws
-- through know that he meant it.
--
-- seat_reopened lives in decline_event alone, the one door the iOS app and the
-- web app withdraw through. leave_event and cancel_pending are left as
-- 20260830150000 wrote them: nothing a member can reach calls them any more
-- (a dead legacy page on iOS, an unused wrapper on the web).
--
-- Deploy send-push first. A row of a kind the function has no copy for is
-- recorded failed and never retried.

-- ===========================================================================
-- 1. A reserve place taken
-- ===========================================================================

create or replace function public.announce_waitlist_join()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_event public.events;
begin
  -- Only a member's own tap. The organizer sending the overflow of a manual
  -- list to the queue (update_event_registration_settings) is his own doing,
  -- and a system insert has nobody to name.
  if v_uid is null or new.user_id is distinct from v_uid then
    return null;
  end if;

  select * into v_event from public.events where id = new.event_id;
  if v_event.id is null
     or v_event.published_at is null
     or v_event.cancelled_at is not null
     or v_event.creator_id = v_uid then
    return null;
  end if;

  insert into public.push_outbox (user_id, type, event_id, actor_id)
  values (v_event.creator_id, 'member_waitlisted', v_event.id, v_uid);
  return null;
end;
$$;

revoke execute on function public.announce_waitlist_join()
  from public, anon, authenticated;

-- A second tap is `on conflict do nothing`, which inserts no row and so fires
-- nothing: one place, one push.
drop trigger if exists trg_announce_waitlist_join on public.event_waitlist;
create trigger trg_announce_waitlist_join
  after insert on public.event_waitlist
  for each row
  execute function public.announce_waitlist_join();

-- ===========================================================================
-- 2. A seat free again after «اكتمل العدد»
-- ===========================================================================

-- Called after drain_waitlist, never from a delete trigger: whether a seat is
-- left depends on whether a waiter just took it.
--
-- p_seats_before is the seat count the caller read before it deleted anything.
-- It is what keeps this to the moment the exercise stops being full: a second
-- withdrawal while a seat is already open says nothing new.
--
-- Only reads events.fill_notified_pct. The mark stays a high-water mark, so
-- «اكتمل العدد» still goes out once per exercise (20260928110000).
create or replace function public.announce_seat_reopened(
  p_event_id uuid,
  p_actor_id uuid,
  p_seats_before int
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_event public.events;
  v_seats int;
begin
  select * into v_event from public.events where id = p_event_id;
  if v_event.id is null
     or v_event.published_at is null
     or v_event.cancelled_at is not null
     -- A locked exercise has a seat nobody can take.
     or v_event.registration_locked
     or v_event.max_participants is null
     -- The group was never told it was full, so "a place is left" is no news.
     or v_event.fill_notified_pct < 100
     -- Not full a moment ago: the organizer raised the cap, or a seat was
     -- already open.
     or p_seats_before < v_event.max_participants
     -- Nobody hurries to an exercise that has kicked off.
     or v_event.start_date <= now() then
    return;
  end if;

  select count(*) into v_seats
  from public.event_participants
  where event_id = p_event_id
    and payment_status in ('pending', 'confirmed');
  -- The reserve list took it: that player has his own push, and no place is left.
  if v_seats >= v_event.max_participants then
    return;
  end if;

  -- The same audience as «اكتمل العدد»: the whole group, seated or not. The
  -- organizer is left out because member_declined already told him.
  insert into public.push_outbox (user_id, type, event_id)
  select wm.user_id, 'seat_reopened', p_event_id
  from public.workspace_members wm
  where wm.workspace_id = v_event.workspace_id
    and wm.user_id is distinct from p_actor_id
    and wm.user_id is distinct from v_event.creator_id;
end;
$$;

revoke execute on function public.announce_seat_reopened(uuid, uuid, int)
  from public, anon, authenticated;

-- ===========================================================================
-- 3. decline_event tells the two withdrawals apart
-- ===========================================================================

-- Reissued from 20260922110000_refund_triggers, the live body: the guards, the
-- refund loop, the deletes and the waitlist drain are byte for byte what they
-- were. What changed is the push (a reserve place given up is not a seat given
-- up) and the two lines around the drain that feed announce_seat_reopened.
create or replace function public.decline_event(
  p_event_id uuid,
  p_reason_code text default null,
  p_reason_text text default null
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_event public.events;
  v_reason_code text := nullif(lower(trim(p_reason_code)), '');
  v_reason_text text := nullif(trim(p_reason_text), '');
  v_removed_participants int := 0;
  v_removed_waitlist int := 0;
  v_seats_before int := 0;
  v_waiters json;
  v_pay record;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if v_reason_code is not null and v_reason_code !~ '^[a-z0-9_-]{1,50}$' then
    raise exception 'Invalid reason code';
  end if;
  if v_reason_text is not null and char_length(v_reason_text) > 500 then
    raise exception 'Reason text is too long';
  end if;

  select * into v_event from public.events where id = p_event_id for update;
  if v_event.id is null then raise exception 'Event not found'; end if;
  if not public.is_workspace_member(v_event.workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if public.is_workspace_owner(v_event.workspace_id, v_uid) then
    raise exception 'Workspace owner cannot decline an event they administer';
  end if;
  if v_event.published_at is null then raise exception 'Event is not published'; end if;
  if v_event.cancelled_at is not null then raise exception 'Event is cancelled'; end if;
  if coalesce(v_event.end_date, v_event.start_date) < now() then
    raise exception 'Event has ended';
  end if;

  -- Money first. The delete below destroys the link between a seat and what it
  -- cost, so the refund is requested while the rows are still here. Only before
  -- the start; afterwards the seat is freed and nothing goes back.
  if now() < v_event.start_date then
    for v_pay in
      select ep.payment_id as payment_id,
             count(*)::int as seats,
             sum(round(coalesce(ep.paid_price_per_person,
                                v_event.price_per_person) * 100))::int as amount
      from public.event_participants ep
      where ep.event_id = p_event_id
        and (ep.user_id = v_uid or (ep.added_by = v_uid and not ep.guest_only))
        and ep.payment_id is not null
      group by ep.payment_id
    loop
      perform public.request_refund(v_pay.payment_id, v_pay.seats,
                                    v_pay.amount, 'withdrew');
    end loop;
  end if;

  -- How full it was while this member still held his seat, for
  -- announce_seat_reopened below.
  select count(*) into v_seats_before
  from public.event_participants
  where event_id = p_event_id
    and payment_status in ('pending', 'confirmed');

  delete from public.event_participants
  where event_id = p_event_id
    and (user_id = v_uid or (added_by = v_uid and not guest_only));
  get diagnostics v_removed_participants = row_count;

  delete from public.event_waitlist
  where event_id = p_event_id and user_id = v_uid;
  get diagnostics v_removed_waitlist = row_count;

  insert into public.event_member_responses
    (event_id, user_id, status, reason_code, reason_text,
     responded_at, updated_at)
  values
    (p_event_id, v_uid, 'declined', v_reason_code, v_reason_text,
     now(), now())
  on conflict (event_id, user_id) do update
  set status = 'declined',
      reason_code = excluded.reason_code,
      reason_text = excluded.reason_text,
      responded_at = excluded.responded_at,
      updated_at = excluded.updated_at;

  -- Leaving the reserve list frees nothing, so the organizer is told it was
  -- the reserve, and by whom. A seat given up, or an invitation turned down,
  -- stays the anonymous push it was.
  if v_removed_participants = 0 and v_removed_waitlist > 0 then
    insert into public.push_outbox (user_id, type, event_id, actor_id)
    values (v_event.creator_id, 'waitlist_left', p_event_id, v_uid);
  else
    insert into public.push_outbox (user_id, type, event_id)
    values (v_event.creator_id, 'member_declined', p_event_id);
  end if;

  perform public.drain_waitlist(p_event_id);

  -- After the drain: a seat the queue took is not a place left.
  if v_removed_participants > 0 then
    perform public.announce_seat_reopened(p_event_id, v_uid, v_seats_before);
  end if;

  select coalesce(json_agg(user_id order by joined_at asc), '[]'::json)
  into v_waiters
  from public.event_waitlist
  where event_id = p_event_id;

  return json_build_object(
    'status', 'declined',
    'event_id', p_event_id,
    'reason_code', v_reason_code,
    'reason_text', v_reason_text,
    'removed_participant_rows', v_removed_participants,
    'removed_waitlist_rows', v_removed_waitlist,
    'waiter_ids', v_waiters
  );
end;
$$;

revoke execute on function public.decline_event(uuid, text, text) from public, anon;
grant execute on function public.decline_event(uuid, text, text) to authenticated;

-- ===========================================================================
-- 4. leave_waitlist says so too
-- ===========================================================================

-- Reissued from 20260724120000_workspace_payment_methods. No current screen
-- leaves the reserve through here (both apps go through decline_event), but
-- it is the function with that name, and a client that does call it should
-- not be the one way to slip out of the queue unannounced.
create or replace function public.leave_waitlist(
  p_event_id uuid,
  p_user_id uuid
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_workspace_id uuid;
  v_event public.events;
begin
  if v_uid is null or p_user_id is distinct from v_uid then
    raise exception 'Not authorized';
  end if;

  select workspace_id into v_workspace_id
  from public.events
  where id = p_event_id;
  if v_workspace_id is null then
    raise exception 'Event not found';
  end if;
  if not public.is_workspace_member(v_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;

  delete from public.event_waitlist
  where event_id = p_event_id and user_id = v_uid;

  -- Only when a place was really given up. This function answers 'left' to a
  -- member who was never queued, and that is not news for anyone.
  if found then
    select * into v_event from public.events where id = p_event_id;
    if v_event.published_at is not null
       and v_event.cancelled_at is null
       and v_event.creator_id is distinct from v_uid then
      insert into public.push_outbox (user_id, type, event_id, actor_id)
      values (v_event.creator_id, 'waitlist_left', p_event_id, v_uid);
    end if;
  end if;

  return json_build_object('status', 'left');
end;
$$;

revoke execute on function public.leave_waitlist(uuid, uuid) from public, anon;
grant execute on function public.leave_waitlist(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261216120000_rating_pushes =====
-- Three pushes that send people back to the ratings.
--
-- All text kinds in push_outbox.type (the column has no check constraint;
-- send-push/copy.ts is the list of kinds it knows):
--
--   rating_momentum     three teammates rated one player   -> the group, but the
--                       within 24 hours                       player and whoever
--                                                             rated him in those 24h
--   match_award_rerate  10 minutes after man of the match  -> the group, but the
--                       is announced                          winner
--   rating_reminder     a member has rated nobody for      -> that member
--                       14 days while his group played
--
-- Nothing here names a rater. A rating stays anonymous: the momentum push
-- names the player who was rated and the group, never who rated him or how.
--
-- Tap routing. The app opens `event_id` and nothing else
-- (Sirr/core/push/PushAppDelegate.swift), and the roster of an exercise is
-- where a player sheet, and its rating, is one tap away. So every row carries
-- an exercise: the man-of-the-match match itself, or for the other two the
-- most recent exercise the group played (rating_push_event_id below).
--
-- rating_momentum and rating_reminder also carry workspace_id, for copy that
-- names the group. apnsData (send-push/apns.ts) then puts workspace_id beside
-- event_id in the payload, which only makes an open app refresh its feed.
--
-- Deploy send-push first. A row of a kind the function has no copy for is
-- recorded failed and never retried.

comment on column public.push_outbox.workspace_id is
  'The group a push is about, for copy that names it (workspace_join_requested, workspace_join_accepted, rating_momentum, rating_reminder). Null on the pushes about an exercise alone.';

-- ===========================================================================
-- 1. Helpers
-- ===========================================================================

-- Where a rating push lands: the latest exercise of the group that has ended,
-- preferring one the player held a seat in, so his card is on that roster.
-- Falls back to the group's next exercise, then to nothing (the tap opens the
-- app).
create or replace function public.rating_push_event_id(
  p_workspace_id uuid,
  p_user_id uuid default null
)
returns uuid
language sql
security definer
set search_path = public
stable
as $$
  select coalesce(
    (
      select e.id
      from public.events e
      where e.workspace_id = p_workspace_id
        and e.published_at is not null
        and e.cancelled_at is null
        and coalesce(e.end_date, e.start_date) <= now()
      order by
        (p_user_id is not null and exists (
          select 1 from public.event_participants ep
          where ep.event_id = e.id
            and ep.user_id = p_user_id
            and ep.payment_status in ('pending', 'confirmed')
        )) desc,
        e.start_date desc,
        e.id
      limit 1
    ),
    public.next_workspace_event_id(p_workspace_id)
  );
$$;

revoke execute on function public.rating_push_event_id(uuid, uuid)
  from public, anon, authenticated;

-- Whether teammates can rate this player in this group right now: the group
-- plays a sport with ratings and the player has a position in it. Without one
-- the rating sheet answers position_required, and a push asking to rate him
-- would lead nowhere.
create or replace function public.is_ratable_in_workspace(
  p_workspace_id uuid,
  p_user_id uuid
)
returns boolean
language sql
security definer
set search_path = public
stable
as $$
  select coalesce((
    select case w.sport
      when 'soccer' then coalesce(trim(u.postion), '') in ('حارس', 'دفاع', 'وسط', 'هجوم')
      when 'volleyball' then exists (
        select 1 from public.user_sports us
        where us.user_id = p_user_id
          and us.sport = 'volleyball'
          and us.position = any(public.sport_positions('volleyball'))
      )
      else false
    end
    from public.workspaces w
    left join public.users u on u.user_id = p_user_id
    where w.id = p_workspace_id
  ), false);
$$;

revoke execute on function public.is_ratable_in_workspace(uuid, uuid)
  from public, anon, authenticated;

-- ===========================================================================
-- 2. «عليه زخم تقييمات»
-- ===========================================================================

-- When the group last heard about one player's momentum. One row per player
-- per group; the push goes out again only once a week has passed.
create table if not exists public.rating_momentum_marks (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  ratee_id uuid not null references auth.users(id) on delete cascade,
  sent_at timestamptz not null,
  primary key (workspace_id, ratee_id)
);
alter table public.rating_momentum_marks enable row level security;
revoke all on public.rating_momentum_marks from public, anon, authenticated;

-- After every rating written, football or volleyball. A rating row is one per
-- (group, rater, player) and its updated_at moves only when the scores do
-- (both submit RPCs skip a no-op update), so "rows of this player touched in
-- the last 24 hours" is "different teammates who rated or re-rated him in the
-- last 24 hours". Three of them is momentum.
--
-- Concurrency: both submit RPCs hold an advisory lock per (group, player)
-- before writing, so two raters of one player never count at the same time.
-- The mark is claimed with a conditional upsert anyway, so a second path
-- that skips the lock still cannot send the push twice.
create or replace function public.announce_rating_momentum()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_window constant interval := interval '24 hours';
  v_count int;
  v_claimed boolean;
  v_event_id uuid;
begin
  if not public.is_workspace_member(new.workspace_id, new.ratee_id) then
    return null;
  end if;

  select count(*) into v_count
  from (
    select rater_id from public.player_ratings
    where workspace_id = new.workspace_id and ratee_id = new.ratee_id
      and updated_at > now() - v_window
    union all
    select rater_id from public.volleyball_ratings
    where workspace_id = new.workspace_id and ratee_id = new.ratee_id
      and updated_at > now() - v_window
  ) recent;
  if v_count < 3 then
    return null;
  end if;

  insert into public.rating_momentum_marks (workspace_id, ratee_id, sent_at)
  values (new.workspace_id, new.ratee_id, now())
  on conflict (workspace_id, ratee_id) do update
    set sent_at = excluded.sent_at
    where rating_momentum_marks.sent_at <= now() - interval '7 days'
  returning true into v_claimed;
  if v_claimed is null then
    return null;
  end if;

  v_event_id := public.rating_push_event_id(new.workspace_id, new.ratee_id);

  -- Everyone the push could send to the rating sheet. Not the player: the
  -- push asks others to rate him. Not the teammates who just rated him: they
  -- made the momentum, and asking them again is asking for the same answer.
  insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
  select wm.user_id, 'rating_momentum', v_event_id, new.ratee_id, new.workspace_id
  from public.workspace_members wm
  where wm.workspace_id = new.workspace_id
    and wm.user_id <> new.ratee_id
    and not exists (
      select 1 from public.player_ratings r
      where r.workspace_id = new.workspace_id and r.ratee_id = new.ratee_id
        and r.rater_id = wm.user_id and r.updated_at > now() - v_window
    )
    and not exists (
      select 1 from public.volleyball_ratings r
      where r.workspace_id = new.workspace_id and r.ratee_id = new.ratee_id
        and r.rater_id = wm.user_id and r.updated_at > now() - v_window
    );
  return null;
end;
$$;

revoke execute on function public.announce_rating_momentum()
  from public, anon, authenticated;

drop trigger if exists trg_announce_rating_momentum on public.player_ratings;
create trigger trg_announce_rating_momentum
  after insert or update on public.player_ratings
  for each row
  execute function public.announce_rating_momentum();

drop trigger if exists trg_announce_rating_momentum on public.volleyball_ratings;
create trigger trg_announce_rating_momentum
  after insert or update on public.volleyball_ratings
  for each row
  execute function public.announce_rating_momentum();

-- ===========================================================================
-- 3. «ودّك تغيّر تقييمه؟» after man of the match
-- ===========================================================================

-- When the re-rate push went out for a poll. Null until then.
alter table public.match_award_polls
  add column if not exists rerate_pushed_at timestamptz;

-- One per person per match, whatever a retry or a second cron run does.
create unique index if not exists match_award_rerate_push_once
  on public.push_outbox (event_id, type, user_id)
  where type = 'match_award_rerate';

-- Once a minute. Ten minutes after the result: the winner's walkout and the
-- team's cheers have had their moment, and the level he played at is still
-- fresh. A poll announced over an hour ago is passed over, so a deploy, or a
-- cron that was down, does not reach back into old matches.
create or replace function public.enqueue_match_award_rerate_pushes()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_poll record;
begin
  for v_poll in
    select p.event_id, c.user_id as winner_user, e.workspace_id,
           e.cancelled_at
    from public.match_award_polls p
    join public.events e on e.id = p.event_id
    left join public.match_award_candidates c
      on c.event_id = p.event_id and c.participant_id = p.winner_participant_id
    where p.rerate_pushed_at is null
      and p.result_announced_at is not null
      and p.result_announced_at <= now() - interval '10 minutes'
      and p.result_announced_at > now() - interval '1 hour'
    for update of p skip locked
  loop
    update public.match_award_polls
      set rerate_pushed_at = now()
      where event_id = v_poll.event_id;

    -- A guest won (no account to rate), the match was called off since, the
    -- winner left the group or cannot be rated there: nothing to ask.
    if v_poll.winner_user is null
       or v_poll.cancelled_at is not null
       or not public.is_workspace_member(v_poll.workspace_id, v_poll.winner_user)
       or not public.is_ratable_in_workspace(v_poll.workspace_id, v_poll.winner_user) then
      continue;
    end if;

    -- The whole group, organizer included, played in it or not: everyone can
    -- rate a teammate. The winner has match_award_won already.
    insert into public.push_outbox (user_id, type, event_id, actor_id)
    select wm.user_id, 'match_award_rerate', v_poll.event_id, v_poll.winner_user
    from public.workspace_members wm
    where wm.workspace_id = v_poll.workspace_id
      and wm.user_id <> v_poll.winner_user
    on conflict do nothing;
  end loop;
end;
$$;

revoke execute on function public.enqueue_match_award_rerate_pushes()
  from public, anon, authenticated;

-- ===========================================================================
-- 4. «من زمان ما قيّمت»
-- ===========================================================================

-- When a member was last reminded. One row per person, across all his groups:
-- the reminder is about him, not about a group.
create table if not exists public.rating_reminder_marks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  sent_at timestamptz not null
);
alter table public.rating_reminder_marks enable row level security;
revoke all on public.rating_reminder_marks from public, anon, authenticated;

-- Once a day. A member is reminded when, all at once:
--   * he has written no rating in any group for 14 days (never counts too),
--   * he has been in the group for at least 14 days, so «من زمان» is true,
--   * the group plays a sport with ratings, and an exercise of it ended in
--     the last 14 days with at least one other member seated: someone he
--     could have rated,
--   * he was not reminded in the last 14 days.
-- One push per person, about the group whose exercise ended last, landing on
-- that exercise's roster. Returns how many were queued.
create or replace function public.enqueue_rating_reminders()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_window constant interval := interval '14 days';
  v_pick record;
  v_claimed boolean;
  v_sent int := 0;
begin
  for v_pick in
    select distinct on (wm.user_id) wm.user_id, wm.workspace_id, e.id as event_id
    from public.workspace_members wm
    join public.workspaces w on w.id = wm.workspace_id
    join public.events e on e.workspace_id = wm.workspace_id
    where w.sport in ('soccer', 'volleyball')
      and wm.joined_at <= now() - v_window
      and e.published_at is not null
      and e.cancelled_at is null
      and coalesce(e.end_date, e.start_date) > now() - v_window
      and coalesce(e.end_date, e.start_date) <= now()
      and exists (
        select 1
        from public.event_participants ep
        join public.workspace_members teammate
          on teammate.workspace_id = wm.workspace_id and teammate.user_id = ep.user_id
        where ep.event_id = e.id
          and ep.user_id <> wm.user_id
          and ep.payment_status in ('pending', 'confirmed')
      )
      and not exists (
        select 1 from public.player_ratings r
        where r.rater_id = wm.user_id and r.updated_at > now() - v_window
      )
      and not exists (
        select 1 from public.volleyball_ratings r
        where r.rater_id = wm.user_id and r.updated_at > now() - v_window
      )
      and not exists (
        select 1 from public.rating_reminder_marks m
        where m.user_id = wm.user_id and m.sent_at > now() - v_window
      )
    order by wm.user_id, coalesce(e.end_date, e.start_date) desc, e.id
  loop
    v_claimed := null;
    insert into public.rating_reminder_marks (user_id, sent_at)
    values (v_pick.user_id, now())
    on conflict (user_id) do update
      set sent_at = excluded.sent_at
      where rating_reminder_marks.sent_at <= now() - v_window
    returning true into v_claimed;
    if v_claimed is null then
      continue;
    end if;

    insert into public.push_outbox (user_id, type, event_id, workspace_id)
    values (v_pick.user_id, 'rating_reminder', v_pick.event_id, v_pick.workspace_id);
    v_sent := v_sent + 1;
  end loop;
  return v_sent;
end;
$$;

revoke execute on function public.enqueue_rating_reminders()
  from public, anon, authenticated;

-- ===========================================================================
-- 5. Schedules
-- ===========================================================================

-- Unschedule by name first: this file is re-applied on every local rebuild,
-- and cron.schedule refuses a duplicate job name. Same shape as
-- retry-pending-refunds (20260922120000).
--
-- rating-reminders at 16:00 UTC, 19:00 in Riyadh: after work, before most
-- evening exercises, and a different hour from the 17:00 event reminders.
do $$
declare
  v_job record;
begin
  for v_job in
    select jobid from cron.job
    where jobname in ('match-award-rerate', 'rating-reminders')
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;

  perform cron.schedule(
    'match-award-rerate',
    '* * * * *',
    $cron$select public.enqueue_match_award_rerate_pushes();$cron$
  );
  perform cron.schedule(
    'rating-reminders',
    '0 16 * * *',
    $cron$select public.enqueue_rating_reminders();$cron$
  );
end;
$$;

notify pgrst, 'reload schema';

-- ===== 20261217100000_missing_roster_pushes =====
-- The four roster pushes 20261216110000 and 20261216100000 left out, added on
-- top of them. Everything those two files do stays as it is.
--
--   1. member_declined names the member who withdrew (actor_id), and the
--      reserve player who took the seat when one did (subject_id). Rows
--      written before this file carry neither and keep the old wording.
--   2. seat_refilled: a full exercise that the reserve list fills straight
--      back up tells the players already seated who left and who came in.
--      seat_reopened stays the push for a place that is really free.
--   3. «اكتمل العدد» can be said again. A freed seat on a full exercise moves
--      events.fill_notified_pct from 100 back to 75 at commit, so the next
--      fill announces event_full again.
--   4. member_joined_workspace: joining an open group through its link tells
--      the owner, by name. Approval groups keep workspace_join_requested.
--
-- Deploy send-push first. A row of a kind the function has no copy for is
-- recorded failed and never retried.

-- ===========================================================================
-- 0. Schema
-- ===========================================================================

alter table public.push_outbox
  add column if not exists subject_id uuid references auth.users(id) on delete set null;

comment on column public.push_outbox.subject_id is
  'A second person the copy names: the reserve player who took a withdrawn seat (member_declined, seat_refilled).';

-- ===========================================================================
-- 1 + 2. decline_event, reissued from 20261216110000
-- ===========================================================================

-- Faris's body unchanged except: the drain is unrolled to keep the first
-- promoted player, member_declined carries actor_id and subject_id (and so
-- moves after the drain), and seat_refilled follows announce_seat_reopened.
create or replace function public.decline_event(
  p_event_id uuid,
  p_reason_code text default null,
  p_reason_text text default null
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_event public.events;
  v_reason_code text := nullif(lower(trim(p_reason_code)), '');
  v_reason_text text := nullif(trim(p_reason_text), '');
  v_removed_participants int := 0;
  v_removed_waitlist int := 0;
  v_seats_before int := 0;
  v_seats_after int;
  v_promoted uuid;
  v_replacement uuid;
  v_waiters json;
  v_pay record;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if v_reason_code is not null and v_reason_code !~ '^[a-z0-9_-]{1,50}$' then
    raise exception 'Invalid reason code';
  end if;
  if v_reason_text is not null and char_length(v_reason_text) > 500 then
    raise exception 'Reason text is too long';
  end if;

  select * into v_event from public.events where id = p_event_id for update;
  if v_event.id is null then raise exception 'Event not found'; end if;
  if not public.is_workspace_member(v_event.workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if public.is_workspace_owner(v_event.workspace_id, v_uid) then
    raise exception 'Workspace owner cannot decline an event they administer';
  end if;
  if v_event.published_at is null then raise exception 'Event is not published'; end if;
  if v_event.cancelled_at is not null then raise exception 'Event is cancelled'; end if;
  if coalesce(v_event.end_date, v_event.start_date) < now() then
    raise exception 'Event has ended';
  end if;

  -- Money first. The delete below destroys the link between a seat and what it
  -- cost, so the refund is requested while the rows are still here. Only before
  -- the start; afterwards the seat is freed and nothing goes back.
  if now() < v_event.start_date then
    for v_pay in
      select ep.payment_id as payment_id,
             count(*)::int as seats,
             sum(round(coalesce(ep.paid_price_per_person,
                                v_event.price_per_person) * 100))::int as amount
      from public.event_participants ep
      where ep.event_id = p_event_id
        and (ep.user_id = v_uid or (ep.added_by = v_uid and not ep.guest_only))
        and ep.payment_id is not null
      group by ep.payment_id
    loop
      perform public.request_refund(v_pay.payment_id, v_pay.seats,
                                    v_pay.amount, 'withdrew');
    end loop;
  end if;

  -- How full it was while this member still held his seat, for
  -- announce_seat_reopened below.
  select count(*) into v_seats_before
  from public.event_participants
  where event_id = p_event_id
    and payment_status in ('pending', 'confirmed');

  delete from public.event_participants
  where event_id = p_event_id
    and (user_id = v_uid or (added_by = v_uid and not guest_only));
  get diagnostics v_removed_participants = row_count;

  delete from public.event_waitlist
  where event_id = p_event_id and user_id = v_uid;
  get diagnostics v_removed_waitlist = row_count;

  insert into public.event_member_responses
    (event_id, user_id, status, reason_code, reason_text,
     responded_at, updated_at)
  values
    (p_event_id, v_uid, 'declined', v_reason_code, v_reason_text,
     now(), now())
  on conflict (event_id, user_id) do update
  set status = 'declined',
      reason_code = excluded.reason_code,
      reason_text = excluded.reason_text,
      responded_at = excluded.responded_at,
      updated_at = excluded.updated_at;

  -- drain_waitlist, unrolled to learn who took the freed seat first.
  loop
    v_promoted := public.promote_from_waitlist(p_event_id);
    exit when v_promoted is null;
    v_replacement := coalesce(v_replacement, v_promoted);
  end loop;

  -- Leaving the reserve list frees nothing, so the organizer is told it was
  -- the reserve, and by whom. A seat given up, or an invitation turned down,
  -- now names the member too (20261217100000), and the reserve player who
  -- took the seat when there was one.
  if v_removed_participants = 0 and v_removed_waitlist > 0 then
    insert into public.push_outbox (user_id, type, event_id, actor_id)
    values (v_event.creator_id, 'waitlist_left', p_event_id, v_uid);
  else
    insert into public.push_outbox (user_id, type, event_id, actor_id, subject_id)
    values (v_event.creator_id, 'member_declined', p_event_id, v_uid, v_replacement);
  end if;

  -- After the drain: a seat the queue took is not a place left.
  if v_removed_participants > 0 then
    perform public.announce_seat_reopened(p_event_id, v_uid, v_seats_before);
  end if;

  -- The reserve list filled a full exercise straight back up. announce_seat_reopened
  -- said nothing (no place is left), so the players already seated hear who
  -- left and who came in. registration_announced is false only for seats this
  -- transaction added: the promoted players, who have waitlist_promoted.
  if v_removed_participants > 0
     and v_replacement is not null
     and v_event.max_participants is not null
     and v_seats_before >= v_event.max_participants then
    select count(*) into v_seats_after
    from public.event_participants
    where event_id = p_event_id
      and payment_status in ('pending', 'confirmed');

    if v_seats_after >= v_event.max_participants then
      insert into public.push_outbox (user_id, type, event_id, actor_id, subject_id)
      select distinct ep.user_id, 'seat_refilled', p_event_id, v_uid, v_replacement
      from public.event_participants ep
      where ep.event_id = p_event_id
        and ep.user_id is not null
        and ep.payment_status in ('pending', 'confirmed')
        and ep.registration_announced
        and ep.user_id is distinct from v_uid
        and ep.user_id is distinct from v_event.creator_id;
    end if;
  end if;

  select coalesce(json_agg(user_id order by joined_at asc), '[]'::json)
  into v_waiters
  from public.event_waitlist
  where event_id = p_event_id;

  return json_build_object(
    'status', 'declined',
    'event_id', p_event_id,
    'reason_code', v_reason_code,
    'reason_text', v_reason_text,
    'removed_participant_rows', v_removed_participants,
    'removed_waitlist_rows', v_removed_waitlist,
    'waiter_ids', v_waiters
  );
end;
$$;

revoke execute on function public.decline_event(uuid, text, text) from public, anon;
grant execute on function public.decline_event(uuid, text, text) to authenticated;

-- ===========================================================================
-- 3. «اكتمل العدد» re-armed
-- ===========================================================================

-- Deferred to commit, on purpose. decline_event calls announce_seat_reopened
-- in the same transaction, and that push needs the mark still at 100; it reads
-- it long before commit. By commit a seat the reserve list took is taken
-- again, so the count check below finds nothing to re-arm and «اكتمل العدد» is
-- not repeated for a seat that never stayed open (seat_refilled said it).
-- Any path that frees a seat re-arms, not only decline_event.
--
-- 75 and not lower: 25/50/75 stay one-time, and small exercises (only 50 and
-- 100) re-arm just the 100.
create or replace function public.rearm_event_full()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.events e
  set fill_notified_pct = 75
  where e.id = old.event_id
    and e.fill_notified_pct = 100
    and e.max_participants is not null
    and (select count(*)
         from public.event_participants ep
         where ep.event_id = e.id
           and ep.payment_status in ('pending', 'confirmed')) < e.max_participants;
  return null;
end;
$$;

revoke execute on function public.rearm_event_full()
  from public, anon, authenticated;

drop trigger if exists trg_rearm_event_full on public.event_participants;
create constraint trigger trg_rearm_event_full
  after delete on public.event_participants
  deferrable initially deferred
  for each row execute function public.rearm_event_full();

-- ===========================================================================
-- 4. join_workspace, reissued from 20261216100000
-- ===========================================================================

-- Faris's body unchanged except the open branch, which now tells the owner.
create or replace function public.join_workspace(p_code text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  w public.workspaces;
  v_status text;
  v_added int := 0;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  select * into w from public.workspaces where invite_code = p_code;
  if w.id is null then raise exception 'Invalid invite link'; end if;

  -- Already inside, or nothing to ask: the link is still a key.
  if w.join_policy = 'open' or public.is_workspace_member(w.id, v_uid) then
    insert into public.workspace_members (workspace_id, user_id)
    values (w.id, v_uid)
    on conflict (workspace_id, user_id) do nothing;
    get diagnostics v_added = row_count;

    -- New in 20261217100000: the owner hears about a real join, by name.
    -- Opening the link again as a member adds no row and rings nobody, and
    -- leaving and rejoining rings him at most once an hour, as requests do.
    if v_added > 0
       and w.owner_id is distinct from v_uid
       and not exists (
         select 1 from public.push_outbox p
         where p.type = 'member_joined_workspace'
           and p.workspace_id = w.id
           and p.actor_id = v_uid
           and p.created_at > now() - interval '1 hour'
       ) then
      insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
      values (
        w.owner_id,
        'member_joined_workspace',
        public.next_workspace_event_id(w.id),
        v_uid,
        w.id
      );
    end if;

    return json_build_object('status', 'joined', 'workspace_id', w.id, 'name', w.name);
  end if;

  select r.status into v_status
  from public.workspace_join_requests r
  where r.workspace_id = w.id and r.user_id = v_uid;

  -- The admin already said no. The row stays, so the link cannot be used to
  -- ask him the same question until he gives in.
  if v_status = 'declined' then
    return json_build_object('status', 'declined', 'name', w.name);
  end if;

  insert into public.workspace_join_requests (workspace_id, user_id)
  values (w.id, v_uid)
  on conflict (workspace_id, user_id) do nothing;

  -- Only a request that is new tells the admin: opening the link again, or
  -- two taps racing, must not ring his phone twice. The hour is for the same
  -- reason from the other side. Withdrawing and asking again makes a new row
  -- each time, and that must not be a way to ring it as often as one likes.
  if found and not exists (
    select 1 from public.push_outbox p
    where p.type = 'workspace_join_requested'
      and p.workspace_id = w.id
      and p.actor_id = v_uid
      and p.created_at > now() - interval '1 hour'
  ) then
    insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
    values (
      w.owner_id,
      'workspace_join_requested',
      public.next_workspace_event_id(w.id),
      v_uid,
      w.id
    );
  end if;

  return json_build_object('status', 'requested', 'name', w.name);
end;
$$;

revoke execute on function public.join_workspace(text) from public, anon;
grant execute on function public.join_workspace(text) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261219100000_match_award_boost =====
-- Man of the match lifts the winner's card, like an in-form card.
--
-- When a poll's winner is announced, the winner gets a permanent bonus on
-- every one of his six attributes, in the group where he won and for the sport
-- that group plays. Ratings stay keyed as they are, per (workspace, player),
-- and a workspace has one sport, so a boost is keyed (workspace, player,
-- sport) and found by the rating RPCs of that sport.
--
-- The rule, decided by the product owner:
--
--   * The bonus is tiered by his displayed overall just before the award
--     (peer average plus every bonus he already has):
--         overall <= 78  -> +4
--         79 .. 88       -> +2
--         >= 89          -> +1
--   * The same bonus goes on all six attributes. The position weights sum to
--     1, so the overall rises by exactly the bonus. Nothing is pushed past 99
--     (a value already above 99 is left where it is, never lowered).
--   * Bonuses stack: each award is tiered on the already boosted overall, and
--     the bonuses add up.
--   * A new award always shows higher than the card of his last award: if
--     peer ratings have pulled his base down since, this award's bonus grows
--     until the new overall is at least (last award's overall + 1), capped at
--     99. It is still one amount on every attribute.
--   * Peer ratings keep moving the base; the bonus rides on top of it.
--
-- Where it is recorded: record_match_award_boost(event_id), from a trigger on
-- match_award_polls when announce_match_award writes the winner. One row per
-- poll (polls are keyed by event_id), so a retry or a second cron run records
-- nothing new. A winner nobody has rated yet, a guest, a cancelled match or a
-- group without ratings gets no row: there is no card to lift.
--
-- Where it is applied, the only RPCs that return a player's average:
-- get_player_rating, get_volleyball_rating, and through them
-- submit_player_rating / submit_volleyball_rating. The change indicator
-- (player_rating_changes) now records the displayed overall, bonus included,
-- and the award itself is recorded there as a movement. get_match_award
-- carries the winner's before and after for the walkout.
--
-- Privacy is unchanged: the bonus is not a rating. Every member could already
-- read the displayed overall before and after the award; no rater id, and
-- nothing about a single rating, is added to any payload.
--
-- Bodies re-issued whole are those of 20261001110000_player_rating_changes.sql,
-- 20261017100000_volleyball_ratings.sql and 20261215100000_player_hometowns.sql
-- with only the marked additions.

-- ===========================================================================
-- 1. The awards
-- ===========================================================================

create table if not exists public.match_award_boosts (
  -- The poll. match_award_polls is keyed by its event. Not a foreign key on
  -- purpose: the boost is permanent, and deleting the match later must not
  -- take it back.
  event_id uuid primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  sport public.sport not null,
  -- Added to each of the six attributes by this award.
  bonus smallint not null check (bonus between 1 and 99),
  -- The displayed overall just before this award, and just after it.
  overall_before integer not null check (overall_before between 0 and 100),
  overall_after integer not null check (overall_after between 0 and 100),
  -- clock_timestamp: "his last award" is ordered by this, and two awards can
  -- land in one transaction.
  created_at timestamptz not null default clock_timestamp(),
  check (overall_after >= overall_before)
);

create index if not exists match_award_boosts_player
  on public.match_award_boosts (workspace_id, user_id, sport, created_at desc);

alter table public.match_award_boosts enable row level security;
revoke all on public.match_award_boosts from public, anon, authenticated;

-- ===========================================================================
-- 2. Helpers
-- ===========================================================================

-- The tier, on the displayed overall before the award.
create or replace function public.match_award_boost_tier(p_overall integer)
returns integer
language sql
immutable
set search_path = public
as $$
  select case
    when p_overall <= 78 then 4
    when p_overall <= 88 then 2
    else 1
  end;
$$;

-- One displayed number (an attribute average or the overall) with the bonus
-- on top. Rounded first, as the RPCs always rounded it. Never past 99, and
-- never below what the ratings alone give: with no bonus this is the plain
-- rounded value, so a player who never won reads exactly as before.
create or replace function public.match_award_boosted(p_value numeric, p_bonus integer)
returns integer
language sql
immutable
set search_path = public
as $$
  select case when p_value is null then null else
    greatest(round(p_value), least(99, round(p_value) + coalesce(p_bonus, 0)))::integer
  end;
$$;

-- Everything he has won in this group, for this sport.
create or replace function public.match_award_bonus(
  p_workspace_id uuid,
  p_user_id uuid,
  p_sport public.sport
)
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(sum(bonus), 0)::integer
  from public.match_award_boosts
  where workspace_id = p_workspace_id and user_id = p_user_id and sport = p_sport;
$$;

-- The peer average overall alone, the way the rating RPCs compute it. Null
-- when nobody has rated him in this group.
create or replace function public.rating_base_overall(
  p_workspace_id uuid,
  p_user_id uuid,
  p_sport public.sport
)
returns integer
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_position text;
begin
  if p_sport = 'soccer' then
    select usr.postion into v_position from public.users usr where usr.user_id = p_user_id;
    return (
      select round(avg(public.player_rating_overall(
        v_position, pace, passing, shooting, stamina, defending, awareness
      )))::integer
      from public.player_ratings
      where workspace_id = p_workspace_id and ratee_id = p_user_id
    );
  elsif p_sport = 'volleyball' then
    v_position := public.volleyball_position(p_user_id);
    return (
      select round(avg(public.volleyball_rating_overall(
        v_position, receiving, setting, attacking, blocking, serving, awareness
      )))::integer
      from public.volleyball_ratings
      where workspace_id = p_workspace_id and ratee_id = p_user_id
    );
  end if;
  return null;
end;
$$;

-- ===========================================================================
-- 3. Recording an award
-- ===========================================================================

create or replace function public.record_match_award_boost(p_event_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_event public.events;
  v_user uuid;
  v_sport public.sport;
  v_base integer;
  v_earned integer;
  v_before integer;
  v_bonus integer;
  v_last integer;
  v_required integer;
  v_after integer;
  v_recorded boolean;
  v_position text;
begin
  if exists (select 1 from public.match_award_boosts where event_id = p_event_id) then
    return;
  end if;

  select c.user_id into v_user
  from public.match_award_polls p
  join public.match_award_candidates c
    on c.event_id = p.event_id and c.participant_id = p.winner_participant_id
  where p.event_id = p_event_id and p.result_announced_at is not null;
  -- No winner, or a guest won: no account, no card.
  if v_user is null then
    return;
  end if;

  select * into v_event from public.events where id = p_event_id;
  if v_event.id is null or v_event.cancelled_at is not null
     or not public.is_workspace_member(v_event.workspace_id, v_user) then
    return;
  end if;
  select sport into v_sport from public.workspaces where id = v_event.workspace_id;
  if v_sport is null or v_sport not in ('soccer', 'volleyball') then
    return;
  end if;

  -- The same lock both submit RPCs take for this player, so a rating written
  -- at the same moment is either wholly before the award or wholly after it.
  perform pg_advisory_xact_lock(
    hashtextextended(v_event.workspace_id::text || ':' || v_user::text, 917));
  if exists (select 1 from public.match_award_boosts where event_id = p_event_id) then
    return;
  end if;

  v_base := public.rating_base_overall(v_event.workspace_id, v_user, v_sport);
  -- Nobody has rated him here yet: there is no displayed overall to tier on.
  if v_base is null then
    return;
  end if;
  v_earned := public.match_award_bonus(v_event.workspace_id, v_user, v_sport);
  v_before := public.match_award_boosted(v_base, v_earned);
  v_bonus := public.match_award_boost_tier(v_before);

  -- Higher than his last man-of-the-match card, whatever the ratings did since.
  select overall_after into v_last
  from public.match_award_boosts
  where workspace_id = v_event.workspace_id and user_id = v_user and sport = v_sport
  order by created_at desc
  limit 1;
  if v_last is not null then
    v_required := least(99, v_last + 1);
    if v_base + v_earned + v_bonus < v_required then
      v_bonus := v_required - (v_base + v_earned);
    end if;
  end if;
  v_after := public.match_award_boosted(v_base, v_earned + v_bonus);

  insert into public.match_award_boosts
    (event_id, workspace_id, user_id, sport, bonus, overall_before, overall_after)
  values
    (p_event_id, v_event.workspace_id, v_user, v_sport, v_bonus, v_before, v_after)
  on conflict (event_id) do nothing
  returning true into v_recorded;

  -- The award is a movement of his displayed overall, and the change
  -- indicator shows it like any other.
  if v_recorded and v_after <> v_before then
    v_position := case v_sport
      when 'soccer' then coalesce((select postion from public.users where user_id = v_user), '')
      else public.volleyball_position(v_user)
    end;
    insert into public.player_rating_changes
      (workspace_id, ratee_id, position, previous_overall, current_overall, changed_at)
    values (v_event.workspace_id, v_user, v_position, v_before, v_after, clock_timestamp())
    on conflict (workspace_id, ratee_id) do update
    set position = excluded.position,
        previous_overall = excluded.previous_overall,
        current_overall = excluded.current_overall,
        changed_at = excluded.changed_at;
  end if;
end;
$$;

-- announce_match_award writes the winner and the announcement together, once
-- per poll. Hooking the write rather than the function leaves announce as it
-- is and catches every path that announces.
create or replace function public.match_award_boost_on_announce()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.record_match_award_boost(new.event_id);
  return null;
end;
$$;

drop trigger if exists match_award_boost_on_announce on public.match_award_polls;
create trigger match_award_boost_on_announce
  after update of winner_participant_id, result_announced_at on public.match_award_polls
  for each row
  when (new.winner_participant_id is not null and new.result_announced_at is not null)
  execute function public.match_award_boost_on_announce();

revoke execute on function
  public.match_award_boost_tier(integer),
  public.match_award_boosted(numeric, integer),
  public.match_award_bonus(uuid, uuid, public.sport),
  public.rating_base_overall(uuid, uuid, public.sport),
  public.record_match_award_boost(uuid),
  public.match_award_boost_on_announce()
  from public, anon, authenticated;

-- ===========================================================================
-- 4. Football ratings, with the bonus
-- ===========================================================================

create or replace function public.get_player_rating(
  p_workspace_id uuid,
  p_user_id uuid
)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_mine public.player_ratings;
  v_count integer;
  v_avg record;
  -- added: man-of-the-match bonus, and the overall shown with it.
  v_bonus integer;
  v_overall integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    raise exception 'Player is not a workspace member';
  end if;

  select usr.postion into v_position
  from public.users usr
  where usr.user_id = p_user_id;

  select * into v_mine
  from public.player_ratings
  where workspace_id = p_workspace_id
    and rater_id = v_uid
    and ratee_id = p_user_id;

  select count(*) into v_count
  from public.player_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_count = 0 then
    return json_build_object(
      'position', coalesce(v_position, ''),
      'has_rated', false,
      'ratings_count', 0,
      'mine', null,
      'average', null
    );
  end if;

  select
    avg(pace) as pace,
    avg(passing) as passing,
    avg(shooting) as shooting,
    avg(stamina) as stamina,
    avg(defending) as defending,
    avg(awareness) as awareness,
    round(avg(public.player_rating_overall(
      v_position, pace, passing, shooting, stamina, defending, awareness
    )))::integer as overall
  into v_avg
  from public.player_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  -- added
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'soccer');
  v_overall := public.match_award_boosted(v_avg.overall, v_bonus);

  return json_build_object(
    'position', coalesce(v_position, ''),
    'has_rated', v_mine.ratee_id is not null,
    'ratings_count', v_count,
    -- The caller's own rating, as he gave it. Not the player's card.
    'mine', case when v_mine.ratee_id is null then null else json_build_object(
        'pace', v_mine.pace,
        'passing', v_mine.passing,
        'shooting', v_mine.shooting,
        'stamina', v_mine.stamina,
        'defending', v_mine.defending,
        'awareness', v_mine.awareness,
        'overall', public.player_rating_overall(
          v_position, v_mine.pace, v_mine.passing, v_mine.shooting,
          v_mine.stamina, v_mine.defending, v_mine.awareness
        ),
        'updated_at', v_mine.updated_at
      ) end,
    'trend', (
      select json_build_object(
        'previous_overall', change.previous_overall,
        'current_overall', change.current_overall,
        'delta', change.current_overall - change.previous_overall,
        'changed_at', change.changed_at
      )
      from public.player_rating_changes change
      where change.workspace_id = p_workspace_id and change.ratee_id = p_user_id
        and change.position = coalesce(v_position, '')
        -- changed: the indicator records the displayed overall, bonus included.
        and change.current_overall = v_overall
    ),
    -- changed: each average and the overall carry the bonus.
    'average', json_build_object(
      'pace', public.match_award_boosted(v_avg.pace, v_bonus),
      'passing', public.match_award_boosted(v_avg.passing, v_bonus),
      'shooting', public.match_award_boosted(v_avg.shooting, v_bonus),
      'stamina', public.match_award_boosted(v_avg.stamina, v_bonus),
      'defending', public.match_award_boosted(v_avg.defending, v_bonus),
      'awareness', public.match_award_boosted(v_avg.awareness, v_bonus),
      'overall', v_overall
    )
  );
end;
$$;

revoke execute on function public.get_player_rating(uuid, uuid) from public, anon;
grant execute on function public.get_player_rating(uuid, uuid) to authenticated;

create or replace function public.submit_player_rating(
  p_workspace_id uuid,
  p_user_id uuid,
  p_pace smallint,
  p_passing smallint,
  p_shooting smallint,
  p_stamina smallint,
  p_defending smallint,
  p_awareness smallint
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_before integer;
  v_after integer;
  -- added
  v_bonus integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if p_user_id = v_uid then
    return json_build_object('status', 'is_self');
  end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    return json_build_object('status', 'not_a_member');
  end if;
  select usr.postion into v_position
  from public.users usr
  where usr.user_id = p_user_id for share;
  if coalesce(trim(v_position), '') not in ('حارس', 'دفاع', 'وسط', 'هجوم') then
    return json_build_object('status', 'position_required');
  end if;
  if num_nonnulls(p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness) <> 6
     or least(p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness) < 0
     or greatest(p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness) > 100 then
    return json_build_object('status', 'out_of_range');
  end if;

  -- Serialize all raters of this player, not only edits by one rater.
  -- The aggregate before/after and its indicator commit together.
  perform pg_advisory_xact_lock(hashtextextended(p_workspace_id::text || ':' || p_user_id::text, 917));
  -- added: the indicator compares displayed overalls, bonus included.
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'soccer');
  select public.match_award_boosted(round(avg(public.player_rating_overall(
    v_position, pace, passing, shooting, stamina, defending, awareness
  ))), v_bonus) into v_before
  from public.player_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  insert into public.player_ratings (
    workspace_id, rater_id, ratee_id,
    pace, passing, shooting, stamina, defending, awareness
  )
  values (
    p_workspace_id, v_uid, p_user_id,
    p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness
  )
  on conflict (workspace_id, rater_id, ratee_id) do update
  set pace = excluded.pace,
      passing = excluded.passing,
      shooting = excluded.shooting,
      stamina = excluded.stamina,
      defending = excluded.defending,
      awareness = excluded.awareness,
      updated_at = now()
  where (player_ratings.pace, player_ratings.passing, player_ratings.shooting,
         player_ratings.stamina, player_ratings.defending, player_ratings.awareness)
    is distinct from
        (excluded.pace, excluded.passing, excluded.shooting,
         excluded.stamina, excluded.defending, excluded.awareness);

  select public.match_award_boosted(round(avg(public.player_rating_overall(
    v_position, pace, passing, shooting, stamina, defending, awareness
  ))), v_bonus) into v_after
  from public.player_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  -- First-ever rating creates a baseline, not an improvement from zero.
  -- No-ops and changes too small to move the displayed total keep the latest
  -- meaningful comparison instead of manufacturing a new trend.
  if v_before is not null and v_before <> v_after then
    insert into public.player_rating_changes
      (workspace_id, ratee_id, position, previous_overall, current_overall, changed_at)
    values (p_workspace_id, p_user_id, v_position, v_before, v_after, clock_timestamp())
    on conflict (workspace_id, ratee_id) do update
    set position = excluded.position,
        previous_overall = excluded.previous_overall,
        current_overall = excluded.current_overall,
        changed_at = excluded.changed_at;
  end if;

  -- Return the refreshed anonymous aggregate with the write, avoiding a second
  -- client round trip.
  return json_build_object(
    'status', 'saved',
    'rating', public.get_player_rating(p_workspace_id, p_user_id)
  );
end;
$$;

revoke execute on function public.submit_player_rating(
  uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint
) from public, anon;
grant execute on function public.submit_player_rating(
  uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint
) to authenticated;

-- ===========================================================================
-- 5. Volleyball ratings, with the bonus
-- ===========================================================================

create or replace function public.get_volleyball_rating(p_workspace_id uuid, p_user_id uuid)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_mine public.volleyball_ratings;
  v_count integer;
  v_avg record;
  -- added
  v_bonus integer;
  v_overall integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    raise exception 'Player is not a workspace member';
  end if;
  v_position := public.volleyball_position(p_user_id);

  select * into v_mine from public.volleyball_ratings
  where workspace_id = p_workspace_id and rater_id = v_uid and ratee_id = p_user_id;
  select count(*) into v_count from public.volleyball_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_count = 0 then
    return json_build_object('sport', 'volleyball', 'position', v_position,
      'has_rated', false, 'ratings_count', 0, 'mine', null, 'average', null);
  end if;

  select avg(receiving) as receiving, avg(setting) as setting, avg(attacking) as attacking,
    avg(blocking) as blocking, avg(serving) as serving, avg(awareness) as awareness,
    round(avg(public.volleyball_rating_overall(
      v_position, receiving, setting, attacking, blocking, serving, awareness
    )))::integer as overall
  into v_avg
  from public.volleyball_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  -- added
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'volleyball');
  v_overall := public.match_award_boosted(v_avg.overall, v_bonus);

  return json_build_object(
    'sport', 'volleyball',
    'position', v_position,
    'has_rated', v_mine.ratee_id is not null,
    'ratings_count', v_count,
    'mine', case when v_mine.ratee_id is null then null else json_build_object(
        'receiving', v_mine.receiving, 'setting', v_mine.setting,
        'attacking', v_mine.attacking, 'blocking', v_mine.blocking,
        'serving', v_mine.serving, 'awareness', v_mine.awareness,
        'overall', public.volleyball_rating_overall(v_position, v_mine.receiving,
          v_mine.setting, v_mine.attacking, v_mine.blocking, v_mine.serving, v_mine.awareness),
        'updated_at', v_mine.updated_at
      ) end,
    'trend', (
      select json_build_object(
        'previous_overall', change.previous_overall,
        'current_overall', change.current_overall,
        'delta', change.current_overall - change.previous_overall,
        'changed_at', change.changed_at)
      from public.player_rating_changes change
      where change.workspace_id = p_workspace_id and change.ratee_id = p_user_id
        -- changed: compared with the displayed overall, bonus included.
        and change.position = v_position and change.current_overall = v_overall
    ),
    -- changed: each average and the overall carry the bonus.
    'average', json_build_object(
      'receiving', public.match_award_boosted(v_avg.receiving, v_bonus),
      'setting', public.match_award_boosted(v_avg.setting, v_bonus),
      'attacking', public.match_award_boosted(v_avg.attacking, v_bonus),
      'blocking', public.match_award_boosted(v_avg.blocking, v_bonus),
      'serving', public.match_award_boosted(v_avg.serving, v_bonus),
      'awareness', public.match_award_boosted(v_avg.awareness, v_bonus),
      'overall', v_overall
    )
  );
end;
$$;

create or replace function public.submit_volleyball_rating(
  p_workspace_id uuid,
  p_user_id uuid,
  p_receiving smallint,
  p_setting smallint,
  p_attacking smallint,
  p_blocking smallint,
  p_serving smallint,
  p_awareness smallint
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_before integer;
  v_after integer;
  -- added
  v_bonus integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if (select sport from public.workspaces where id = p_workspace_id) <> 'volleyball' then
    raise exception 'Not a volleyball workspace';
  end if;
  if p_user_id = v_uid then return json_build_object('status', 'is_self'); end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    return json_build_object('status', 'not_a_member');
  end if;
  select position into v_position from public.user_sports
  where user_id = p_user_id and sport = 'volleyball' for share;
  if v_position is null or not v_position = any(public.sport_positions('volleyball')) then
    return json_build_object('status', 'position_required');
  end if;
  if num_nonnulls(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) <> 6
     or least(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) < 0
     or greatest(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) > 100 then
    return json_build_object('status', 'out_of_range');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_workspace_id::text || ':' || p_user_id::text, 917));
  -- added: the indicator compares displayed overalls, bonus included.
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'volleyball');
  select public.match_award_boosted(round(avg(public.volleyball_rating_overall(
    v_position, receiving, setting, attacking, blocking, serving, awareness))), v_bonus)
  into v_before
  from public.volleyball_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  insert into public.volleyball_ratings (workspace_id, rater_id, ratee_id,
    receiving, setting, attacking, blocking, serving, awareness)
  values (p_workspace_id, v_uid, p_user_id,
    p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness)
  on conflict (workspace_id, rater_id, ratee_id) do update
  set receiving = excluded.receiving, setting = excluded.setting,
      attacking = excluded.attacking, blocking = excluded.blocking,
      serving = excluded.serving, awareness = excluded.awareness, updated_at = now()
  where (volleyball_ratings.receiving, volleyball_ratings.setting, volleyball_ratings.attacking,
         volleyball_ratings.blocking, volleyball_ratings.serving, volleyball_ratings.awareness)
    is distinct from
        (excluded.receiving, excluded.setting, excluded.attacking,
         excluded.blocking, excluded.serving, excluded.awareness);

  select public.match_award_boosted(round(avg(public.volleyball_rating_overall(
    v_position, receiving, setting, attacking, blocking, serving, awareness))), v_bonus)
  into v_after
  from public.volleyball_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_before is not null and v_before <> v_after then
    insert into public.player_rating_changes
      (workspace_id, ratee_id, position, previous_overall, current_overall, changed_at)
    values (p_workspace_id, p_user_id, v_position, v_before, v_after, clock_timestamp())
    on conflict (workspace_id, ratee_id) do update
    set position = excluded.position, previous_overall = excluded.previous_overall,
        current_overall = excluded.current_overall, changed_at = excluded.changed_at;
  end if;

  return json_build_object('status', 'saved',
    'rating', public.get_volleyball_rating(p_workspace_id, p_user_id));
end;
$$;

revoke execute on function
  public.get_volleyball_rating(uuid, uuid),
  public.submit_volleyball_rating(uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint)
  from public, anon;
grant execute on function
  public.get_volleyball_rating(uuid, uuid),
  public.submit_volleyball_rating(uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint)
  to authenticated;

-- ===========================================================================
-- 6. The winner's before and after, for the walkout
-- ===========================================================================

create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  announcing boolean := false;
  revealed boolean;
  award public.player_portrait_jobs;
  players jsonb;
  total integer;
  voters integer;
  winner uuid;
  cheers jsonb;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now()
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  -- Closed is not yet revealed: the result waits for announce_match_award
  -- (the minute job) and, for up to three minutes after it, for the winner's
  -- man-of-the-match image, so nobody spends their one walkout without it.
  if closed then
    select * into award from public.player_portrait_jobs
      where event_id = e.id and kind = 'award';
    announcing := p.result_announced_at is null
      or (coalesce(award.status = 'running', false)
          and now() < p.result_announced_at + interval '3 minutes');
  end if;
  revealed := closed and not announcing;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if revealed then
    winner := coalesce(p.winner_participant_id, public.match_award_winner(e.id));
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', ch.user_id, 'name', coalesce(u.name, 'لاعب'), 'avatarURL', u.avatar_url,
      'emoji', ch.emoji, 'note', ch.note, 'updatedAt', ch.updated_at
    ) order by ch.updated_at desc), '[]'::jsonb) into cheers
    from public.match_award_cheers ch
    left join public.users u on u.user_id = ch.user_id
    where ch.event_id = e.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url, 'regionId', c.region_id,
    -- added: the place the player put on his profile, for the walkout.
    'hometown', case when c.hometown_name is not null then jsonb_build_object(
      'name', c.hometown_name, 'latitude', c.hometown_lat, 'longitude', c.hometown_lng) end,
    'votes', case when revealed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when announcing then 'announcing' when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when revealed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'winnerAwardImageURL', case when revealed and award.status = 'done' then award.result_path end,
    -- added (20261219100000): what this award did to the winner's card. Both
    -- numbers were already on his card for every member to read.
    'winnerBoost', case when revealed then (
      select jsonb_build_object('bonus', b.bonus,
        'overallBefore', b.overall_before, 'overallAfter', b.overall_after)
      from public.match_award_boosts b where b.event_id = e.id) end,
    'canCheer', revealed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;

notify pgrst, 'reload schema';

-- ===== 20261219110000_hometown_boundaries =====
-- Hometown borders: the walkout's map lights the real border of the place a
-- player picked (his village's own outline when OpenStreetMap has one, else
-- the governorate it is in), filled, and closes in on it.
--
-- The app looks the border up once, when the player confirms his place, and
-- saves it with the rest of his hometown. The shape is
--   {"kind": "village", "name": "ذو عين",
--    "polygons": [[[[lon, lat], ...], ...], ...]}
-- polygons -> rings (first the outline, then holes) -> points, already
-- simplified on the phone to a few hundred points (well under the 64 KB cap).
-- A place saved without a border keeps the old walkout: its region.
--
-- get_match_award is re-issued whole: the body is that of
-- 20261219100000_match_award_boost.sql with only the marked addition. The
-- border goes to the winner alone, once the result is revealed: the walkout
-- is his, and get_my_match_awards carries up to twenty awards.

alter table public.users
  add column if not exists hometown_boundary jsonb
    constraint users_hometown_boundary_shape check (
      hometown_boundary is null or (
        jsonb_typeof(hometown_boundary) = 'object'
        and jsonb_typeof(hometown_boundary->'polygons') = 'array'
        and jsonb_typeof(hometown_boundary->'kind') = 'string'
        and octet_length(hometown_boundary::text) < 65536));

alter table public.match_award_candidates
  add column if not exists hometown_boundary jsonb;

-- Body of 20261215100000_player_hometowns.sql, copying the border too.
create or replace function public.match_award_candidate_hometown()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.user_id is not null then
    select u.hometown_name, u.hometown_lat, u.hometown_lng,
           -- added: the border saved with the place.
           u.hometown_boundary,
           coalesce(new.region_id, u.hometown_region_id)
      into new.hometown_name, new.hometown_lat, new.hometown_lng,
           new.hometown_boundary, new.region_id
      from public.users u where u.user_id = new.user_id;
  end if;
  return new;
end $$;

revoke all on function public.match_award_candidate_hometown() from public, anon, authenticated;

create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  announcing boolean := false;
  revealed boolean;
  award public.player_portrait_jobs;
  players jsonb;
  total integer;
  voters integer;
  winner uuid;
  cheers jsonb;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now()
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  -- Closed is not yet revealed: the result waits for announce_match_award
  -- (the minute job) and, for up to three minutes after it, for the winner's
  -- man-of-the-match image, so nobody spends their one walkout without it.
  if closed then
    select * into award from public.player_portrait_jobs
      where event_id = e.id and kind = 'award';
    announcing := p.result_announced_at is null
      or (coalesce(award.status = 'running', false)
          and now() < p.result_announced_at + interval '3 minutes');
  end if;
  revealed := closed and not announcing;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if revealed then
    winner := coalesce(p.winner_participant_id, public.match_award_winner(e.id));
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', ch.user_id, 'name', coalesce(u.name, 'لاعب'), 'avatarURL', u.avatar_url,
      'emoji', ch.emoji, 'note', ch.note, 'updatedAt', ch.updated_at
    ) order by ch.updated_at desc), '[]'::jsonb) into cheers
    from public.match_award_cheers ch
    left join public.users u on u.user_id = ch.user_id
    where ch.event_id = e.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url, 'regionId', c.region_id,
    -- added: the place the player put on his profile, for the walkout.
    'hometown', case when c.hometown_name is not null then jsonb_build_object(
      'name', c.hometown_name, 'latitude', c.hometown_lat, 'longitude', c.hometown_lng,
      -- added (20261219110000): the place's border, for the winner's walkout.
      'boundary', case when revealed and c.participant_id = winner then c.hometown_boundary end) end,
    'votes', case when revealed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when announcing then 'announcing' when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when revealed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'winnerAwardImageURL', case when revealed and award.status = 'done' then award.result_path end,
    -- added (20261219100000): what this award did to the winner's card. Both
    -- numbers were already on his card for every member to read.
    'winnerBoost', case when revealed then (
      select jsonb_build_object('bonus', b.bonus,
        'overallBefore', b.overall_before, 'overallAfter', b.overall_after)
      from public.match_award_boosts b where b.event_id = e.id) end,
    'canCheer', revealed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;

revoke all on function public.get_match_award(uuid) from public, anon;
grant execute on function public.get_match_award(uuid) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261221100000_match_award_no_image =====
-- Man of the match: no generated image. The award card carries the winner's
-- own player-card photo, so the result no longer asks the player-portrait
-- Edge Function (OpenAI) for one, and no longer waits for it.
--
-- announce_match_award is re-issued whole: the body is that of
-- 20261209110000_match_award_portraits.sql without the award job. With no
-- job, get_match_award reveals the result as soon as it is announced and
-- winnerAwardImageURL stays null; get_match_award itself is unchanged.
-- Push enqueueing is unchanged. The match_award_boost trigger still fires on
-- the poll update.

create or replace function public.announce_match_award(p_event_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.match_award_polls;
  winner_user uuid;
begin
  select * into p from public.match_award_polls where event_id = p_event_id for update;
  if p.event_id is null or p.result_announced_at is not null or p.closes_at > now() then
    return;
  end if;
  p.winner_participant_id := public.match_award_winner(p_event_id);
  update public.match_award_polls
    set winner_participant_id = p.winner_participant_id, result_announced_at = now()
    where event_id = p_event_id;
  select user_id into winner_user from public.match_award_candidates
    where event_id = p_event_id and participant_id = p.winner_participant_id;
  if winner_user is not null then
    insert into public.push_outbox(user_id, type, event_id)
      values (winner_user, 'match_award_won', p_event_id)
      on conflict do nothing;
  end if;
  insert into public.push_outbox(user_id, type, event_id)
    select v.user_id, 'match_award_result', p_event_id from public.match_award_voters v
    join public.events e on e.id = v.event_id
    where v.event_id = p_event_id and e.cancelled_at is null
      and v.user_id is distinct from winner_user
      and public.is_workspace_member(e.workspace_id, v.user_id)
    on conflict do nothing;
end $$;

notify pgrst, 'reload schema';

notify pgrst, 'reload schema';

-- ===== record what ran =====
insert into supabase_migrations.schema_migrations (version, name) values
  ('20260901100000', 'player_card'),
  ('20260914100000', 'match_awards'),
  ('20261009100000', 'lineup_thoughts'),
  ('20261009110000', 'registration_reactions'),
  ('20261016100000', 'match_award_walkout'),
  ('20261017100000', 'volleyball_ratings'),
  ('20261109100000', 'pick_players'),
  ('20261203100000', 'match_award_opens_at_the_end'),
  ('20261209100000', 'player_portraits'),
  ('20261209100500', 'player_portrait_buckets'),
  ('20261209110000', 'match_award_portraits'),
  ('20261215100000', 'player_hometowns'),
  ('20261216100000', 'workspace_join_requests'),
  ('20261216110000', 'reserve_and_reopened_seat_pushes'),
  ('20261216120000', 'rating_pushes'),
  ('20261217100000', 'missing_roster_pushes'),
  ('20261219100000', 'match_award_boost'),
  ('20261219110000', 'hometown_boundaries'),
  ('20261221100000', 'match_award_no_image')
on conflict (version) do nothing;

commit;
