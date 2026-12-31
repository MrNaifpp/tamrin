-- Run against a local migrated database only. Rolls back every fixture.
-- Storage buckets live in 20261209100500_player_portrait_buckets.sql and are
-- checked on the sandbox project; the local stack has no storage schema.
begin;
create or replace function pg_temp.mvp_auth(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims',
  case when uid is null then '' else json_build_object('sub',uid,'role','authenticated')::text end, true); end $$;
create or replace function pg_temp.mvp_assert(ok boolean, message text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'FAIL: %',message; end if; end $$;
create or replace function pg_temp.mvp_denied(statement text) returns void language plpgsql as $$
begin
  begin execute statement;
  exception when others then return;
  end;
  raise exception 'FAIL: accepted forbidden operation: %',statement;
end $$;

insert into auth.users(id,email) select ('75000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'portrait'||i||'@test.local' from generate_series(1,2) i;
insert into public.users(user_id,name) select id,'لاعب '||right(id::text,1) from auth.users where email like 'portrait%@test.local';

do $$
declare
  me uuid := '75000000-0000-0000-0000-000000000001';
  other uuid := '75000000-0000-0000-0000-000000000002';
  r jsonb;
  j uuid;
  first_job uuid;
begin
  -- Three tries, each finished before the next.
  r := public.begin_player_card_job(me);
  perform pg_temp.mvp_assert(r->>'status'='started' and (r->>'attempts_left')::int=2, 'first try starts with 2 left');
  first_job := (r->>'job_id')::uuid;

  -- A second request while the first runs is the same job, not a new try.
  r := public.begin_player_card_job(me);
  perform pg_temp.mvp_assert(r->>'status'='running' and (r->>'job_id')::uuid=first_job, 'running job is returned');
  perform pg_temp.mvp_assert((select player_card_attempts=1 from public.users where user_id=me), 'running job claims no try');

  perform public.finish_player_portrait_job(first_job, me||'/'||first_job||'.png', null);
  perform pg_temp.mvp_assert((select status='done' and result_path is not null and finished_at is not null
    from public.player_portrait_jobs where id=first_job), 'done job keeps its result');

  r := public.begin_player_card_job(me);
  perform pg_temp.mvp_assert(r->>'status'='started' and (r->>'attempts_left')::int=1, 'second try leaves 1');
  j := (r->>'job_id')::uuid;

  -- OpenAI failed: the try comes back, once.
  perform public.finish_player_portrait_job(j, null, 'openai_error');
  perform pg_temp.mvp_assert((select status='failed' and error='openai_error' from public.player_portrait_jobs where id=j), 'failed job records the error');
  perform pg_temp.mvp_assert((select player_card_attempts=1 from public.users where user_id=me), 'failed try is given back');
  perform public.finish_player_portrait_job(j, null, 'openai_error');
  perform pg_temp.mvp_assert((select player_card_attempts=1 from public.users where user_id=me), 'finishing twice refunds once');

  r := public.begin_player_card_job(me);
  perform public.finish_player_portrait_job((r->>'job_id')::uuid, 'x.png', null);
  r := public.begin_player_card_job(me);
  perform pg_temp.mvp_assert(r->>'status'='started' and (r->>'attempts_left')::int=0, 'third try leaves 0');
  perform public.finish_player_portrait_job((r->>'job_id')::uuid, 'y.png', null);
  r := public.begin_player_card_job(me);
  perform pg_temp.mvp_assert(r->>'status'='no_attempts' and (r->>'attempts_left')::int=0, 'fourth try is refused');
  perform pg_temp.mvp_assert((select count(*)=4 from public.player_portrait_jobs where user_id=me), 'refused try makes no job');

  -- The player cannot reset his own counter through the users table.
  perform pg_temp.mvp_auth(me);
  update public.users set player_card_attempts=0 where user_id=me;
  perform pg_temp.mvp_auth(null);
  perform pg_temp.mvp_assert((select player_card_attempts=3 from public.users where user_id=me), 'counter cannot be reset by the player');

  -- Publishing a card stamps the time on the server.
  perform pg_temp.mvp_auth(me);
  update public.users set player_card_url='https://x/card.png?v=1', player_card_generated_at='2000-01-01' where user_id=me;
  perform pg_temp.mvp_auth(null);
  perform pg_temp.mvp_assert((select player_card_generated_at > '2001-01-01' from public.users where user_id=me), 'publish time is set by the server');

  -- Clients see only their own jobs and cannot run the job functions.
  perform public.begin_player_card_job(other);
  perform pg_temp.mvp_auth(me);
  set local role authenticated;
  perform pg_temp.mvp_assert((select count(*)=4 from public.player_portrait_jobs), 'player sees only his jobs');
  perform pg_temp.mvp_denied(format('select public.begin_player_card_job(%L)', me));
  perform pg_temp.mvp_denied(format('select public.finish_player_portrait_job(%L,null,null)', first_job));
  perform pg_temp.mvp_denied(format('insert into public.player_portrait_jobs(user_id,kind) values (%L,''card'')', me));
  perform pg_temp.mvp_denied(format('update public.player_portrait_jobs set status=''done'' where user_id=%L', me));
  reset role;
  perform pg_temp.mvp_auth(null);
end $$;

-- A job that never finished (worker died, OpenAI hung) gives its try back and
-- frees the player to start again.
do $$
declare
  other uuid := '75000000-0000-0000-0000-000000000002';
  stuck uuid;
  r jsonb;
begin
  select id into stuck from public.player_portrait_jobs where user_id=other and status='running';
  update public.player_portrait_jobs set created_at=now()-interval '6 minutes' where id=stuck;
  perform pg_temp.mvp_assert((select player_card_attempts=1 from public.users where user_id=other), 'fixture: one try spent');
  r := public.begin_player_card_job(other);
  perform pg_temp.mvp_assert((select status='failed' and error='timed_out' from public.player_portrait_jobs where id=stuck), 'stale job is closed as timed out');
  perform pg_temp.mvp_assert(r->>'status'='started' and (r->>'job_id')::uuid<>stuck and (r->>'attempts_left')::int=2, 'stale try is refunded before a new one starts');

  -- The app sweeps its own stale job when the card page opens.
  update public.player_portrait_jobs set created_at=now()-interval '6 minutes' where id=(r->>'job_id')::uuid;
  perform pg_temp.mvp_auth(other);
  perform pg_temp.mvp_assert(public.expire_my_stale_player_card_jobs()=1, 'player can sweep his stale job');
  perform pg_temp.mvp_auth(null);
  perform pg_temp.mvp_assert((select player_card_attempts=0 from public.users where user_id=other), 'swept job refunds its try');

  -- A second users row for the same player starts with his real count.
  update public.users set player_card_attempts=3 where user_id=other;
  -- The sandbox table has no key on user_id; drop the local one (rolled back
  -- with everything else) so the second row really goes in.
  alter table public.users drop constraint users_pkey cascade;
  perform pg_temp.mvp_auth(other);
  insert into public.users(user_id,name,player_card_attempts) values (other,'نسخة',0);
  perform pg_temp.mvp_auth(null);
  perform pg_temp.mvp_assert((select count(*)=2 and min(player_card_attempts)=3 from public.users where user_id=other), 'second row starts with the real count');
  perform pg_temp.mvp_assert(public.begin_player_card_job(other)->>'status'='no_attempts', 'a duplicate row does not reset the tries');
end $$;

-- Man of the match: the result shows once announced; no image is made.
insert into public.workspaces(id,name,owner_id) values ('75000000-0000-0000-0001-000000000001','بورتريه','75000000-0000-0000-0000-000000000001');
insert into public.workspace_members(workspace_id,user_id) values
('75000000-0000-0000-0001-000000000001','75000000-0000-0000-0000-000000000001'),
('75000000-0000-0000-0001-000000000001','75000000-0000-0000-0000-000000000002');
insert into public.events(id,workspace_id,creator_id,name,start_date,end_date,published_at)
select ('75000000-0000-0000-0002-00000000000'||i)::uuid,'75000000-0000-0000-0001-000000000001','75000000-0000-0000-0000-000000000001',
  'مباراة '||i,now()+interval '1 hour',now()+interval '2 hours',now()-interval '1 day' from generate_series(1,3) i;
insert into public.event_participants(id,event_id,user_id,payment_status)
select ('75000000-0000-0000-0003-0000000000'||i||'1')::uuid,('75000000-0000-0000-0002-00000000000'||i)::uuid,'75000000-0000-0000-0000-000000000001'::uuid,'confirmed' from generate_series(1,3) i
union all
select ('75000000-0000-0000-0003-0000000000'||i||'2')::uuid,('75000000-0000-0000-0002-00000000000'||i)::uuid,'75000000-0000-0000-0000-000000000002'::uuid,'confirmed' from generate_series(1,3) i;
insert into public.event_participants(id,event_id,guest_name,added_by,payment_status)
select ('75000000-0000-0000-0003-0000000000'||i||'3')::uuid,('75000000-0000-0000-0002-00000000000'||i)::uuid,'ضيف','75000000-0000-0000-0000-000000000001'::uuid,'confirmed' from generate_series(1,3) i;
-- Seats are taken before the match; a finished one takes nobody.
update public.events set start_date=now()-interval '3 hours',end_date=now()-interval '2 hours'
  where workspace_id='75000000-0000-0000-0001-000000000001';
insert into public.match_award_polls(event_id,opened_at,closes_at)
select ('75000000-0000-0000-0002-00000000000'||i)::uuid,now()-interval '2 hours',now()-interval '1 minute' from generate_series(1,3) i;
insert into public.match_award_candidates(event_id,participant_id,user_id,name,portrait_url,ordinal)
select ('75000000-0000-0000-0002-00000000000'||i)::uuid,('75000000-0000-0000-0003-0000000000'||i||'1')::uuid,'75000000-0000-0000-0000-000000000001'::uuid,'نجم','https://x/card.png'::text,1 from generate_series(1,3) i
union all
select ('75000000-0000-0000-0002-00000000000'||i)::uuid,('75000000-0000-0000-0003-0000000000'||i||'2')::uuid,'75000000-0000-0000-0000-000000000002'::uuid,'زميل',null,2 from generate_series(1,3) i
union all
select ('75000000-0000-0000-0002-00000000000'||i)::uuid,('75000000-0000-0000-0003-0000000000'||i||'3')::uuid,null,'ضيف',null,3 from generate_series(1,3) i;
insert into public.match_award_voters(event_id,user_id)
select ('75000000-0000-0000-0002-00000000000'||i)::uuid,u from generate_series(1,3) i,
  unnest(array['75000000-0000-0000-0000-000000000001','75000000-0000-0000-0000-000000000002']::uuid[]) u;
-- Events 1 and 2: the carded player wins. Event 3: the guest wins.
insert into public.match_award_votes(event_id,user_id,participant_id) values
('75000000-0000-0000-0002-000000000001','75000000-0000-0000-0000-000000000002','75000000-0000-0000-0003-000000000011'),
('75000000-0000-0000-0002-000000000002','75000000-0000-0000-0000-000000000002','75000000-0000-0000-0003-000000000021'),
('75000000-0000-0000-0002-000000000003','75000000-0000-0000-0000-000000000002','75000000-0000-0000-0003-000000000033');

do $$
declare
  me uuid := '75000000-0000-0000-0000-000000000001';
  e1 uuid := '75000000-0000-0000-0002-000000000001';
  e2 uuid := '75000000-0000-0000-0002-000000000002';
  e3 uuid := '75000000-0000-0000-0002-000000000003';
  a jsonb;
  job public.player_portrait_jobs;
begin
  perform pg_temp.mvp_auth(me);
  a := public.get_match_award(e1);
  perform pg_temp.mvp_assert(a->>'status'='announcing' and a->'winnerId'='null'::jsonb and a->'totalVotes'='null'::jsonb,
    'closed but not yet announced is announcing, with nothing revealed');
  perform pg_temp.mvp_assert(a->'players'->0->'votes'='null'::jsonb, 'announcing hides vote counts');

  -- No generated image (20261221100000): announcing makes no award job and
  -- the result shows at once, with no image URL.
  perform pg_temp.mvp_auth(null);
  perform public.announce_match_award(e1);
  perform public.announce_match_award(e1);
  perform pg_temp.mvp_assert(not exists(select 1 from public.player_portrait_jobs where event_id=e1 and kind='award'), 'a win makes no award image job');
  perform pg_temp.mvp_auth(me);
  a := public.get_match_award(e1);
  perform pg_temp.mvp_assert(a->>'status'='closed' and not a ? 'winnerAwardImageURL'
    and a->>'winnerId'='75000000-0000-0000-0003-000000000011', 'carded winner shows at once, without an image');

  -- His card is the one on his profile (20261231110000), not the copy taken
  -- when he was nominated: one he placed again since then is the one shown.
  perform pg_temp.mvp_assert(a->'players'->0->>'portraitURL'='https://x/card.png?v=1', 'the award shows his current card');
  update public.users set player_card_url='https://x/card.png?v=2' where user_id=me;
  a := public.get_match_award(e1);
  perform pg_temp.mvp_assert(a->'players'->0->>'portraitURL'='https://x/card.png?v=2', 'a card placed again reaches the award');
  update public.users set player_card_url=null where user_id=me;
  a := public.get_match_award(e1);
  perform pg_temp.mvp_assert(a->'players'->0->>'portraitURL'='https://x/card.png', 'a deleted card falls back to the nominated one');
  update public.users set player_card_url='https://x/card.png?v=1' where user_id=me;

  -- An award picture made before 1.10 is not handed out any more.
  insert into public.player_portrait_jobs(user_id,kind,event_id,status,source_url,result_path)
    values(me,'award',e1,'done','https://x/card.png','https://x/award.png');
  a := public.get_match_award(e1);
  perform pg_temp.mvp_assert(not a ? 'winnerAwardImageURL' and a->>'status'='closed', 'an old generated picture stays out of the answer');

  -- A guest winner shows at once too.
  perform pg_temp.mvp_auth(null);
  perform public.announce_match_award(e3);
  perform pg_temp.mvp_assert(not exists(select 1 from public.player_portrait_jobs where event_id=e3), 'guest winner gets no job');
  perform pg_temp.mvp_auth(me);
  a := public.get_match_award(e3);
  perform pg_temp.mvp_assert(a->>'status'='closed' and a->>'winnerId'='75000000-0000-0000-0003-000000000033'
    and (a->>'totalVotes')::int=1 and a->'players'->2->'portraitURL'='null'::jsonb, 'guest winner shows at once, with counts');
  perform pg_temp.mvp_auth(null);
end $$;

rollback;
