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

rollback;
