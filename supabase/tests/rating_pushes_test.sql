-- «عليه زخم تقييمات», «ودّك تغيّر تقييمه؟» after man of the match, and
-- «من زمان ما قيّمت». Local stack only:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/rating_pushes_test.sql
--
-- now() is fixed for the whole transaction, so "24 hours ago" and "14 days
-- ago" are made by moving timestamps back by hand, never by waiting.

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

-- Rows of one kind, to one recipient (null: to anyone), about one group or
-- event (null: any).
create or replace function pg_temp.pushes(p_type text, p_user uuid default null,
                                          p_workspace uuid default null,
                                          p_event uuid default null)
returns int
language sql as $$
  select count(*)::int from public.push_outbox
  where type = p_type
    and (p_user is null or user_id = p_user)
    and (p_workspace is null or workspace_id = p_workspace)
    and (p_event is null or event_id = p_event);
$$;

insert into auth.users (id, email) values
  ('5a000000-0000-0000-0000-000000000001', 'rating-push-owner@test.local'),
  ('5a000000-0000-0000-0000-000000000002', 'rating-push-a@test.local'),
  ('5a000000-0000-0000-0000-000000000003', 'rating-push-b@test.local'),
  ('5a000000-0000-0000-0000-000000000004', 'rating-push-c@test.local'),
  ('5a000000-0000-0000-0000-000000000005', 'rating-push-d@test.local'),
  ('5a000000-0000-0000-0000-000000000006', 'rating-push-e@test.local'),
  ('5a000000-0000-0000-0000-000000000007', 'rating-push-g@test.local'),
  ('5a000000-0000-0000-0000-000000000008', 'rating-push-h@test.local'),
  ('5a000000-0000-0000-0000-000000000009', 'rating-push-k@test.local');

-- G has no position: nobody can rate him.
insert into public.users (user_id, name, postion) values
  ('5a000000-0000-0000-0000-000000000001', 'منظم التقييم', 'دفاع'),
  ('5a000000-0000-0000-0000-000000000002', 'فهد', 'وسط'),
  ('5a000000-0000-0000-0000-000000000003', 'سالم', 'دفاع'),
  ('5a000000-0000-0000-0000-000000000004', 'ناصر', 'هجوم'),
  ('5a000000-0000-0000-0000-000000000005', 'تركي', 'حارس'),
  ('5a000000-0000-0000-0000-000000000006', 'بدر', 'وسط'),
  ('5a000000-0000-0000-0000-000000000007', 'غازي', null),
  ('5a000000-0000-0000-0000-000000000008', 'هشام', 'دفاع'),
  ('5a000000-0000-0000-0000-000000000009', 'خالد', 'هجوم');

do $$
declare
  O constant uuid := '5a000000-0000-0000-0000-000000000001';
  A constant uuid := '5a000000-0000-0000-0000-000000000002';
  B constant uuid := '5a000000-0000-0000-0000-000000000003';
  C constant uuid := '5a000000-0000-0000-0000-000000000004';
  D constant uuid := '5a000000-0000-0000-0000-000000000005';
  E constant uuid := '5a000000-0000-0000-0000-000000000006';
  G constant uuid := '5a000000-0000-0000-0000-000000000007';
  H constant uuid := '5a000000-0000-0000-0000-000000000008';
  K constant uuid := '5a000000-0000-0000-0000-000000000009';
  -- W: football, the momentum and reminder group.
  W constant uuid := '5a000000-0000-0001-0000-000000000001';
  -- V: volleyball, momentum through the other ratings table.
  V constant uuid := '5a000000-0000-0001-0000-000000000002';
  -- X: football, man of the match.
  X constant uuid := '5a000000-0000-0001-0000-000000000003';
  -- Z: football, last played three weeks ago.
  Z constant uuid := '5a000000-0000-0001-0000-000000000004';
  -- Exercises of W: P ended three days ago with A seated, Q two days ago with B.
  P constant uuid := '5a000000-0000-0002-0000-000000000001';
  Q constant uuid := '5a000000-0000-0002-0000-000000000002';
  -- Matches of X, and of Z.
  M1 constant uuid := '5a000000-0000-0002-0000-000000000011';
  M2 constant uuid := '5a000000-0000-0002-0000-000000000012';
  M3 constant uuid := '5a000000-0000-0002-0000-000000000013';
  ZE constant uuid := '5a000000-0000-0002-0000-000000000021';
  -- Seats of the winners.
  SA constant uuid := '5a000000-0000-0003-0000-000000000001';
  SB constant uuid := '5a000000-0000-0003-0000-000000000002';
  SG constant uuid := '5a000000-0000-0003-0000-000000000003';
  v_row public.push_outbox;
  v_count int;
  v_users uuid[];
begin
  insert into public.workspaces (id, name, owner_id, sport) values
    (W, 'شباب الخميس', O, 'soccer'),
    (V, 'طائرة الجمعة', O, 'volleyball'),
    (X, 'دوري الأحد', O, 'soccer'),
    (Z, 'مجموعة نايمة', O, 'soccer');

  insert into public.workspace_members (workspace_id, user_id, joined_at) values
    (W, O, now() - interval '30 days'), (W, A, now() - interval '30 days'),
    (W, B, now() - interval '30 days'), (W, C, now() - interval '30 days'),
    (W, D, now() - interval '30 days'), (W, E, now() - interval '30 days'),
    -- H joined three days ago: «من زمان» is not true for him.
    (W, H, now() - interval '3 days'),
    (V, O, now()), (V, A, now()), (V, B, now()), (V, C, now()), (V, D, now()),
    (X, O, now()), (X, A, now()), (X, B, now()), (X, G, now()),
    (Z, O, now() - interval '60 days'), (Z, K, now() - interval '60 days');

  insert into public.user_sports (user_id, sport, position) values
    (A, 'volleyball', 'ليبرو');

  insert into public.events (id, workspace_id, creator_id, name, start_date, end_date, published_at) values
    (P, W, O, 'تمرين الثلاثاء', now() - interval '3 days 2 hours', now() - interval '3 days', now() - interval '5 days'),
    (Q, W, O, 'تمرين الأربعاء', now() - interval '2 days 2 hours', now() - interval '2 days', now() - interval '5 days'),
    (M1, X, O, 'نهائي الأحد', now() - interval '2 hours', now() - interval '1 hour', now() - interval '1 day'),
    (M2, X, O, 'مباراة قديمة', now() - interval '4 hours', now() - interval '3 hours', now() - interval '1 day'),
    (M3, X, O, 'مباراة غازي', now() - interval '2 hours', now() - interval '1 hour', now() - interval '1 day'),
    (ZE, Z, O, 'تمرين قديم', now() - interval '21 days 2 hours', now() - interval '21 days', now() - interval '25 days');

  insert into public.event_participants (id, event_id, user_id, payment_status) values
    (gen_random_uuid(), P, A, 'confirmed'),
    (gen_random_uuid(), Q, B, 'confirmed'),
    (SA, M1, A, 'confirmed'),
    (SB, M2, B, 'confirmed'),
    (SG, M3, G, 'confirmed'),
    (gen_random_uuid(), ZE, K, 'confirmed'),
    (gen_random_uuid(), ZE, O, 'confirmed');

  -- =====================================================================
  -- A. Momentum
  -- =====================================================================

  -- 1. Two teammates rate A: not momentum yet.
  if pg_temp.rate(B, W, A, 70) <> 'saved' or pg_temp.rate(C, W, A, 72) <> 'saved' then
    raise exception 'FAIL: setup, the first two ratings of A were refused';
  end if;
  if pg_temp.pushes('rating_momentum') <> 0 then
    raise exception 'FAIL: two ratings announced momentum';
  end if;

  -- 2. The third: one push each to the owner, E and H, naming A, about W,
  --    landing on P (the last exercise A played), not Q (later, without
  --    him). Not A, and not B, C or D, who just rated him.
  perform pg_temp.rate(D, W, A, 75);
  select array_agg(user_id order by user_id) into v_users
  from public.push_outbox where type = 'rating_momentum' and workspace_id = W;
  if v_users is distinct from array[O, E, H] then
    raise exception 'FAIL: momentum reached %, expected the owner, E and H', v_users;
  end if;
  select * into v_row from public.push_outbox
  where type = 'rating_momentum' and user_id = O;
  if v_row.actor_id is distinct from A or v_row.event_id is distinct from P then
    raise exception 'FAIL: momentum row %', row_to_json(v_row);
  end if;

  -- 3. A fourth rating, a changed one and a repeated one within the week:
  --    nothing new.
  perform pg_temp.rate(B, W, A, 78);
  perform pg_temp.rate(B, W, A, 78);
  perform pg_temp.rate(E, W, A, 66);
  if pg_temp.pushes('rating_momentum', null, W) <> 3 then
    raise exception 'FAIL: momentum was announced twice in a week';
  end if;

  -- 4. A week on, momentum is news again. E rated him this time, so E is
  --    left out of the second round.
  update public.rating_momentum_marks set sent_at = now() - interval '8 days'
  where workspace_id = W and ratee_id = A;
  perform pg_temp.rate(C, W, A, 80);
  if pg_temp.pushes('rating_momentum', null, W) <> 5
     or pg_temp.pushes('rating_momentum', E, W) <> 1 then
    raise exception 'FAIL: the second week reached % rows, expected 5 with one to E',
      pg_temp.pushes('rating_momentum', null, W);
  end if;

  -- 5. A rating older than 24 hours is not part of a streak. B rated E a day
  --    and an hour ago; C and D today makes two.
  perform pg_temp.rate(B, W, E, 60);
  update public.player_ratings set updated_at = now() - interval '25 hours'
  where workspace_id = W and rater_id = B and ratee_id = E;
  perform pg_temp.rate(C, W, E, 61);
  perform pg_temp.rate(D, W, E, 62);
  if pg_temp.pushes('rating_momentum', null, W) <> 5 then
    raise exception 'FAIL: a rating from yesterday counted toward momentum';
  end if;
  -- The owner makes three. B's old rating does not leave him out, and E,
  -- who never held a seat, lands on the latest exercise of the group.
  perform pg_temp.rate(O, W, E, 63);
  select array_agg(user_id order by user_id) into v_users
  from public.push_outbox
  where type = 'rating_momentum' and workspace_id = W and actor_id = E;
  if v_users is distinct from array[A, B, H] then
    raise exception 'FAIL: E''s momentum reached %, expected A, B and H', v_users;
  end if;
  if exists (select 1 from public.push_outbox
             where type = 'rating_momentum' and actor_id = E and event_id is distinct from Q) then
    raise exception 'FAIL: E''s momentum did not land on the latest exercise';
  end if;

  -- 6. Volleyball ratings count the same way.
  insert into public.volleyball_ratings
    (workspace_id, rater_id, ratee_id, receiving, setting, attacking, blocking, serving, awareness)
  values (V, B, A, 50, 50, 50, 50, 50, 50), (V, C, A, 55, 55, 55, 55, 55, 55);
  if pg_temp.pushes('rating_momentum', null, V) <> 0 then
    raise exception 'FAIL: two volleyball ratings announced momentum';
  end if;
  insert into public.volleyball_ratings
    (workspace_id, rater_id, ratee_id, receiving, setting, attacking, blocking, serving, awareness)
  values (V, D, A, 60, 60, 60, 60, 60, 60);
  if pg_temp.pushes('rating_momentum', null, V) <> 1
     or pg_temp.pushes('rating_momentum', O, V) <> 1 then
    raise exception 'FAIL: volleyball momentum reached % rows, expected the owner alone',
      pg_temp.pushes('rating_momentum', null, V);
  end if;

  -- =====================================================================
  -- B. «ودّك تغيّر تقييمه؟» ten minutes after man of the match
  -- =====================================================================

  -- M1 announced five minutes ago (A won), M2 two hours ago (B won), M3
  -- eleven minutes ago (G won, and G has no position).
  insert into public.match_award_polls
    (event_id, opened_at, closes_at, result_announced_at, winner_participant_id) values
    (M1, now() - interval '1 hour', now() - interval '6 minutes', now() - interval '5 minutes', SA),
    (M2, now() - interval '3 hours', now() - interval '2 hours', now() - interval '2 hours', SB),
    (M3, now() - interval '1 hour', now() - interval '12 minutes', now() - interval '11 minutes', SG);
  insert into public.match_award_candidates (event_id, participant_id, user_id, name, ordinal) values
    (M1, SA, A, 'فهد', 1),
    (M2, SB, B, 'سالم', 1),
    (M3, SG, G, 'غازي', 1);

  -- 7. Too early for M1, too late for M2, and nobody can rate G.
  perform public.enqueue_match_award_rerate_pushes();
  if pg_temp.pushes('match_award_rerate') <> 0 then
    raise exception 'FAIL: a re-rate push went out early, late or for an unratable winner';
  end if;
  if (select rerate_pushed_at from public.match_award_polls where event_id = M3) is null then
    raise exception 'FAIL: M3 was not marked done';
  end if;
  if (select rerate_pushed_at from public.match_award_polls where event_id = M2) is not null then
    raise exception 'FAIL: a poll from two hours ago was picked up';
  end if;

  -- 8. Ten minutes on: the whole group but the winner, naming him.
  update public.match_award_polls set result_announced_at = now() - interval '11 minutes'
  where event_id = M1;
  perform public.enqueue_match_award_rerate_pushes();
  select array_agg(user_id order by user_id) into v_users
  from public.push_outbox where type = 'match_award_rerate' and event_id = M1;
  if v_users is distinct from array[O, B, G] then
    raise exception 'FAIL: the re-rate push reached %, expected the owner, B and G', v_users;
  end if;
  if exists (select 1 from public.push_outbox
             where type = 'match_award_rerate' and actor_id is distinct from A) then
    raise exception 'FAIL: the re-rate push does not name the winner';
  end if;

  -- 9. Once per match.
  update public.match_award_polls set rerate_pushed_at = null where event_id = M1;
  perform public.enqueue_match_award_rerate_pushes();
  perform public.enqueue_match_award_rerate_pushes();
  if pg_temp.pushes('match_award_rerate') <> 3 then
    raise exception 'FAIL: the re-rate push went out twice';
  end if;

  -- =====================================================================
  -- C. «من زمان ما قيّمت»
  -- =====================================================================

  -- A's only rating in W is fifteen days old. Today B, C, D, E and the owner
  -- have all rated someone.
  insert into public.player_ratings
    (workspace_id, rater_id, ratee_id, pace, passing, shooting, stamina,
     defending, awareness, created_at, updated_at)
  values (W, A, C, 60, 60, 60, 60, 60, 60,
          now() - interval '15 days', now() - interval '15 days');

  -- 10. A and nobody else from W. P had nobody but A, so A lands on Q.
  --     H joined three days ago; K's group last played three weeks ago.
  perform public.enqueue_rating_reminders();
  if pg_temp.pushes('rating_reminder', A, W, Q) <> 1 then
    raise exception 'FAIL: A was not reminded about W on Q';
  end if;
  select count(*) into v_count from public.push_outbox
  where type = 'rating_reminder' and user_id in (O, B, C, D, E, G, H, K);
  if v_count <> 0 then
    raise exception 'FAIL: % reminders to people who rated lately, joined lately or had nothing to rate', v_count;
  end if;

  -- 11. Not again within fourteen days.
  perform public.enqueue_rating_reminders();
  if pg_temp.pushes('rating_reminder', A) <> 1 then
    raise exception 'FAIL: A was reminded twice in two weeks';
  end if;

  -- 12. Fourteen days on, still silent: reminded again.
  update public.rating_reminder_marks set sent_at = now() - interval '15 days' where user_id = A;
  perform public.enqueue_rating_reminders();
  if pg_temp.pushes('rating_reminder', A) <> 2 then
    raise exception 'FAIL: A was not reminded after fourteen more days';
  end if;

  -- 13. A rating resets it.
  update public.rating_reminder_marks set sent_at = now() - interval '15 days' where user_id = A;
  perform pg_temp.rate(A, W, D, 70);
  perform public.enqueue_rating_reminders();
  if pg_temp.pushes('rating_reminder', A) <> 2 then
    raise exception 'FAIL: A was reminded the day he rated';
  end if;

  -- =====================================================================
  -- D. Locked down and scheduled
  -- =====================================================================

  if has_function_privilege('authenticated', 'public.enqueue_rating_reminders()', 'execute')
     or has_function_privilege('anon', 'public.enqueue_rating_reminders()', 'execute')
     or has_function_privilege('authenticated', 'public.enqueue_match_award_rerate_pushes()', 'execute')
     or has_function_privilege('authenticated', 'public.announce_rating_momentum()', 'execute')
     or has_function_privilege('authenticated', 'public.rating_push_event_id(uuid, uuid)', 'execute')
     or has_function_privilege('authenticated', 'public.is_ratable_in_workspace(uuid, uuid)', 'execute') then
    raise exception 'FAIL: a client can run one of the rating push functions';
  end if;
  if (select count(*) from cron.job
      where jobname in ('match-award-rerate', 'rating-reminders')) <> 2 then
    raise exception 'FAIL: the two cron jobs are not scheduled';
  end if;

  raise notice 'PASS: rating_pushes';
end;
$$;

rollback;
