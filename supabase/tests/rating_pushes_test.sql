-- Nothing asks anybody to rate. «فلان عليه زخم تقييمات» and «من زمان ما قيّمت»
-- went away with 20261231140000, the question about the man of the match's
-- rating with 20261231120000. Rating itself works as it did. Local stack only:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/rating_pushes_test.sql

begin;

create or replace function pg_temp.set_auth(uid uuid) returns void
language plpgsql as $$
begin
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated')::text,
    true
  );
end;
$$;

-- One football rating through the real RPC, every attribute at p_score.
create or replace function pg_temp.rate(p_rater uuid, p_workspace uuid, p_ratee uuid, p_score int)
returns text
language plpgsql as $$
declare
  v_result json;
begin
  perform pg_temp.set_auth(p_rater);
  v_result := public.submit_player_rating(
    p_workspace, p_ratee,
    p_score::smallint, p_score::smallint, p_score::smallint,
    p_score::smallint, p_score::smallint, p_score::smallint
  );
  return v_result->>'status';
end;
$$;

insert into auth.users (id, email) values
  ('5a000000-0000-0000-0000-000000000001', 'rating-push-owner@test.local'),
  ('5a000000-0000-0000-0000-000000000002', 'rating-push-a@test.local'),
  ('5a000000-0000-0000-0000-000000000003', 'rating-push-b@test.local'),
  ('5a000000-0000-0000-0000-000000000004', 'rating-push-c@test.local'),
  ('5a000000-0000-0000-0000-000000000005', 'rating-push-d@test.local'),
  ('5a000000-0000-0000-0000-000000000007', 'rating-push-g@test.local');

-- G has no position: nobody can rate him.
insert into public.users (user_id, name, postion) values
  ('5a000000-0000-0000-0000-000000000001', 'منظم التقييم', 'دفاع'),
  ('5a000000-0000-0000-0000-000000000002', 'فهد', 'وسط'),
  ('5a000000-0000-0000-0000-000000000003', 'سالم', 'دفاع'),
  ('5a000000-0000-0000-0000-000000000004', 'ناصر', 'هجوم'),
  ('5a000000-0000-0000-0000-000000000005', 'تركي', 'حارس'),
  ('5a000000-0000-0000-0000-000000000007', 'غازي', '');

do $$
declare
  O constant uuid := '5a000000-0000-0000-0000-000000000001';
  A constant uuid := '5a000000-0000-0000-0000-000000000002';
  B constant uuid := '5a000000-0000-0000-0000-000000000003';
  C constant uuid := '5a000000-0000-0000-0000-000000000004';
  D constant uuid := '5a000000-0000-0000-0000-000000000005';
  G constant uuid := '5a000000-0000-0000-0000-000000000007';
  W constant uuid := '5a000000-0000-0001-0000-000000000001';
  V constant uuid := '5a000000-0000-0001-0000-000000000002';
  X constant uuid := '5a000000-0000-0001-0000-000000000003';
  -- An exercise of W that ended three days ago, A in it.
  P constant uuid := '5a000000-0000-0002-0000-000000000001';
  -- Matches of X.
  M1 constant uuid := '5a000000-0000-0002-0000-000000000011';
  M2 constant uuid := '5a000000-0000-0002-0000-000000000012';
  M3 constant uuid := '5a000000-0000-0002-0000-000000000013';
  -- Seats of the winners.
  SA constant uuid := '5a000000-0000-0003-0000-000000000001';
  SB constant uuid := '5a000000-0000-0003-0000-000000000002';
  SG constant uuid := '5a000000-0000-0003-0000-000000000003';
  v_before int;
  v_name text;
begin
  insert into public.workspaces (id, name, owner_id, sport) values
    (W, 'شباب الخميس', O, 'soccer'),
    (V, 'طائرة الجمعة', O, 'volleyball'),
    (X, 'دوري الأحد', O, 'soccer');

  insert into public.workspace_members (workspace_id, user_id, joined_at) values
    (W, O, now() - interval '30 days'), (W, A, now() - interval '30 days'),
    (W, B, now() - interval '30 days'), (W, C, now() - interval '30 days'),
    (W, D, now() - interval '30 days'),
    (V, O, now()), (V, A, now()), (V, B, now()), (V, C, now()), (V, D, now()),
    (X, O, now()), (X, A, now()), (X, B, now()), (X, G, now());

  insert into public.user_sports (user_id, sport, position) values (A, 'volleyball', 'ليبرو');

  insert into public.events (id, workspace_id, creator_id, name, start_date, end_date, published_at) values
    (P, W, O, 'تمرين الثلاثاء', now() - interval '3 days 2 hours', now() - interval '3 days', now() - interval '5 days'),
    (M1, X, O, 'نهائي الأحد', now() - interval '2 hours', now() - interval '1 hour', now() - interval '1 day'),
    (M2, X, O, 'مباراة قديمة', now() - interval '4 hours', now() - interval '3 hours', now() - interval '1 day'),
    (M3, X, O, 'مباراة غازي', now() - interval '2 hours', now() - interval '1 hour', now() - interval '1 day');

  -- These matches are over, and a finished match takes nobody: the guard steps
  -- aside while the seats people held in them are written.
  alter table public.event_participants disable trigger trg_guard_event_participant_insert;
  insert into public.event_participants (id, event_id, user_id, payment_status) values
    (gen_random_uuid(), P, A, 'confirmed'),
    (gen_random_uuid(), P, B, 'confirmed'),
    (SA, M1, A, 'confirmed'),
    (SB, M2, B, 'confirmed'),
    (SG, M3, G, 'confirmed');
  -- What seating them put in line fires now, so the trigger can go back on.
  set constraints all immediate;
  set constraints all deferred;
  alter table public.event_participants enable trigger trg_guard_event_participant_insert;

  -- =====================================================================
  -- A. The whole group rates one player in an evening
  -- =====================================================================

  -- 1. Football through the RPC, volleyball through its own table. Every
  --    rating is saved, and nobody hears about any of it.
  select count(*) into v_before from public.push_outbox;
  if pg_temp.rate(B, W, A, 70) <> 'saved' or pg_temp.rate(C, W, A, 72) <> 'saved'
     or pg_temp.rate(D, W, A, 75) <> 'saved' or pg_temp.rate(O, W, A, 78) <> 'saved' then
    raise exception 'FAIL: a rating was refused';
  end if;
  insert into public.volleyball_ratings
    (workspace_id, rater_id, ratee_id, receiving, setting, attacking, blocking, serving, awareness)
  values (V, B, A, 50, 50, 50, 50, 50, 50), (V, C, A, 55, 55, 55, 55, 55, 55),
         (V, D, A, 60, 60, 60, 60, 60, 60);
  if (select count(*) from public.player_ratings where workspace_id = W and ratee_id = A) <> 4
     or (select count(*) from public.volleyball_ratings where workspace_id = V and ratee_id = A) <> 3 then
    raise exception 'FAIL: a rating was not kept';
  end if;
  if (select count(*) from public.push_outbox) <> v_before then
    raise exception 'FAIL: rating a player told somebody';
  end if;

  -- 2. Gone, not only idle: what sent the two, when, and what they kept.
  foreach v_name in array array[
    'public.announce_rating_momentum()',
    'public.enqueue_rating_reminders()',
    'public.rating_push_event_id(uuid, uuid)'
  ] loop
    if to_regprocedure(v_name) is not null then
      raise exception 'FAIL: % is still there', v_name;
    end if;
  end loop;
  foreach v_name in array array['public.rating_momentum_marks', 'public.rating_reminder_marks'] loop
    if to_regclass(v_name) is not null then raise exception 'FAIL: % is still there', v_name; end if;
  end loop;
  if exists (select 1 from pg_trigger where tgname = 'trg_announce_rating_momentum') then
    raise exception 'FAIL: a rating still fires the momentum trigger';
  end if;
  if exists (select 1 from cron.job where jobname = 'rating-reminders'
             or command ilike '%enqueue_rating_reminders%') then
    raise exception 'FAIL: the rating reminder is still scheduled';
  end if;

  -- =====================================================================
  -- B. Nothing asks about the man of the match's rating
  -- =====================================================================

  -- Three matches, their winners announced five minutes, eleven minutes and
  -- two hours ago: before, inside and after the time it used to go out.
  insert into public.match_award_polls
    (event_id, opened_at, closes_at, result_announced_at, winner_participant_id) values
    (M1, now() - interval '1 hour', now() - interval '12 minutes', now() - interval '11 minutes', SA),
    (M2, now() - interval '3 hours', now() - interval '2 hours', now() - interval '2 hours', SB),
    (M3, now() - interval '1 hour', now() - interval '6 minutes', now() - interval '5 minutes', SG);
  insert into public.match_award_candidates (event_id, participant_id, user_id, name, ordinal) values
    (M1, SA, A, 'فهد', 1),
    (M2, SB, B, 'سالم', 1),
    (M3, SG, G, 'غازي', 1);

  -- 3. The function, its job and its mark are gone, not only idle.
  if to_regprocedure('public.enqueue_match_award_rerate_pushes()') is not null then
    raise exception 'FAIL: the re-rate function is still there';
  end if;
  if exists (select 1 from cron.job where jobname = 'match-award-rerate'
             or command ilike '%rerate%') then
    raise exception 'FAIL: the re-rate job is still scheduled';
  end if;
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'match_award_polls'
               and column_name = 'rerate_pushed_at') then
    raise exception 'FAIL: match_award_polls still keeps the re-rate mark';
  end if;

  -- 4. What does run every minute for these polls says nothing about ratings.
  perform public.enqueue_match_award_notifications();
  if exists (select 1 from public.push_outbox
             where type in ('match_award_rerate', 'rating_momentum', 'rating_reminder')) then
    raise exception 'FAIL: somebody was asked to rate';
  end if;

  raise notice 'PASS: rating_pushes';
end;
$$;

rollback;
