-- The vote waits until its three nominees have a card and a place
-- (20261231130000). Run against a local migrated database only. Rolls back
-- every fixture.
--
-- now() stands still inside one transaction, so the waits are tested by moving
-- the nomination back in time and running the minute job.
begin;
create or replace function pg_temp.auth_as(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims',json_build_object('sub',uid,'role','authenticated')::text,true); end $$;
create or replace function pg_temp.ok(passed boolean, message text) returns void language plpgsql as $$
begin if passed is distinct from true then raise exception 'FAIL: %',message; end if; end $$;
create or replace function pg_temp.denied(statement text) returns void language plpgsql as $$
begin
  begin execute statement;
  exception when others then return;
  end;
  raise exception 'FAIL: accepted: %',statement;
end $$;
create or replace function pg_temp.person(i int) returns uuid language sql as $$
  select ('75000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid $$;
create or replace function pg_temp.event(i int) returns uuid language sql as $$
  select ('75000000-0000-0000-0002-'||lpad(i::text,12,'0'))::uuid $$;
create or replace function pg_temp.seat(e int, i int) returns uuid language sql as $$
  select ('75000000-0000-0000-'||lpad((100+e)::text,4,'0')||'-'||lpad(i::text,12,'0'))::uuid $$;
create or replace function pg_temp.pushes(e int, kind text) returns bigint language sql as $$
  select count(*) from public.push_outbox where event_id=pg_temp.event(e) and type=kind $$;
create or replace function pg_temp.give_card(i int) returns void language sql as $$
  update public.users set player_card_url='https://cards.test/'||i||'.png' where user_id=pg_temp.person(i) $$;
create or replace function pg_temp.give_place(i int) returns void language sql as $$
  update public.users set hometown_name='ذو عين', hometown_lat=19.93, hometown_lng=41.44, hometown_region_id='sa-11',
    hometown_boundary='{"kind":"village","polygons":[]}' where user_id=pg_temp.person(i) $$;

-- 1 organizer · 2 has both · 3 has neither · 4 has a card only · 5 a member who
-- did not play · 6 in another group · 7 plays and has both
insert into auth.users(id,email) select pg_temp.person(i),'wait'||i||'@test.local' from generate_series(1,7) i;
insert into public.users(user_id,name,postion) select pg_temp.person(i),'لاعب '||i,'وسط' from generate_series(1,7) i;
insert into public.workspaces(id,name,owner_id) values ('75000000-0000-0000-0001-000000000001','انتظار المرشحين',pg_temp.person(1));
insert into public.workspace_members(workspace_id,user_id)
  select '75000000-0000-0000-0001-000000000001',pg_temp.person(i) from unnest(array[1,2,3,4,5,7]) i
  on conflict do nothing;
update public.match_award_settings set enabled_at=now()-interval '3 days';
-- Seats are taken before the match, which then ends.
insert into public.events(id,workspace_id,creator_id,name,start_date,end_date,published_at)
  select pg_temp.event(i),'75000000-0000-0000-0001-000000000001',pg_temp.person(1),'مباراة '||i,
    now()+interval '1 hour',now()+interval '2 hours',now()-interval '1 day' from generate_series(1,9) i;
insert into public.event_participants(id,event_id,user_id,payment_status)
  select pg_temp.seat(e,i),pg_temp.event(e),pg_temp.person(i),'confirmed'
  from generate_series(1,9) e, unnest(array[1,2,3,4,7]) i;
insert into public.event_participants(id,event_id,guest_name,added_by,payment_status)
  select pg_temp.seat(e,8),pg_temp.event(e),'ضيف',pg_temp.person(1),'pending' from generate_series(1,9) e;
update public.events set start_date=now()-interval '2 hours', end_date=now()-interval '6 minutes'
  where workspace_id='75000000-0000-0000-0001-000000000001';
select pg_temp.give_card(2), pg_temp.give_place(2), pg_temp.give_card(4), pg_temp.give_card(7), pg_temp.give_place(7);
delete from public.push_outbox;

-- ---------------------------------------------------------------------------
-- Held until the last of them saves
-- ---------------------------------------------------------------------------
do $$
declare a jsonb; e uuid := pg_temp.event(1); three uuid[] := array[pg_temp.seat(1,3),pg_temp.seat(1,2),pg_temp.seat(1,4)];
begin
  perform pg_temp.auth_as(pg_temp.person(1));
  a := public.get_match_award(e);
  perform pg_temp.ok((select (x->>'needsCard')::boolean and (x->>'needsPlace')::boolean
    from jsonb_array_elements(a->'players') x where x->>'userId'=pg_temp.person(3)::text),'the list says he has neither');
  perform pg_temp.ok((select not (x->>'needsCard')::boolean and (x->>'needsPlace')::boolean
    from jsonb_array_elements(a->'players') x where x->>'userId'=pg_temp.person(4)::text),'the list says his place is missing');
  perform pg_temp.ok((select not (x->>'needsCard')::boolean and not (x->>'needsPlace')::boolean
    from jsonb_array_elements(a->'players') x where x->>'name'='ضيف'),'a guest owes nothing');

  a := public.nominate_match_award(e,three,null,true);
  perform pg_temp.ok(a->>'status'='nomination' and not (a->>'canNominate')::boolean and not (a->>'canVote')::boolean,
    'named, not open');
  perform pg_temp.ok(jsonb_array_length(a->'players')=3 and a->'players'->0->>'userId'=pg_temp.person(3)::text,
    'the organizer sees his three, in his order');
  perform pg_temp.ok((a->'players'->0->>'needsCard')::boolean and (a->'players'->0->>'needsPlace')::boolean
    and not (a->'players'->1->>'needsCard')::boolean and not (a->'players'->1->>'needsPlace')::boolean
    and not (a->'players'->2->>'needsCard')::boolean and (a->'players'->2->>'needsPlace')::boolean,'and what each one is missing');
  perform pg_temp.ok((a->'waiting'->>'deadline')::timestamptz=now()+interval '15 minutes'
    and (a->'waiting'->>'opensAt')::timestamptz=now()+interval '20 minutes','with both times');
  perform pg_temp.ok(a->'closesAt' is null and a->'todo'='null'::jsonb,'nothing else leaks into it');
  perform pg_temp.ok(pg_temp.pushes(1,'match_award_vote')=0,'nobody is asked to vote yet');
  perform pg_temp.ok((select count(*)=0 from public.match_award_voters where event_id=e),'there are no ballots yet');
  perform pg_temp.ok(pg_temp.pushes(1,'match_award_nominated')=2,'only the two who are missing something are told');
  perform pg_temp.ok((select details='{"needsCard":true,"needsPlace":true}'::jsonb from public.push_outbox
    where event_id=e and type='match_award_nominated' and user_id=pg_temp.person(3)),'he is told both things');
  perform pg_temp.ok((select details='{"needsCard":false,"needsPlace":true}'::jsonb from public.push_outbox
    where event_id=e and type='match_award_nominated' and user_id=pg_temp.person(4)),'he is told only his place');

  -- A retry, or a second phone, changes nothing and sends nothing.
  a := public.nominate_match_award(e,array[three[3],three[2],three[1]],null,true);
  perform pg_temp.ok(a->>'status'='nomination' and pg_temp.pushes(1,'match_award_nominated')=2,'a retry is quiet');
  perform pg_temp.denied(format('select public.nominate_match_award(%L,ARRAY[%L,%L,%L]::uuid[],null,true)',
    e,pg_temp.seat(1,2),pg_temp.seat(1,3),pg_temp.seat(1,7)));

  -- What everyone else is told.
  perform pg_temp.auth_as(pg_temp.person(5));
  a := public.get_match_award(e);
  perform pg_temp.ok(a->>'status'='nomination' and a->'players'='[]'::jsonb and a->'waiting'='null'::jsonb
    and a->'todo'='null'::jsonb and not (a->>'isNominated')::boolean,'a member learns nothing');
  perform pg_temp.ok(public.my_match_award_todo() is null,'and has nothing to do');
  perform pg_temp.auth_as(pg_temp.person(2));
  a := public.get_match_award(e);
  perform pg_temp.ok(a->'players'='[]'::jsonb and a->'waiting'='null'::jsonb and a->'todo'='null'::jsonb
    and public.my_match_award_todo() is null,'a nominee who has both owes nothing and sees no names');
  perform pg_temp.ok((a->>'isNominated')::boolean,'but is told that he is one of the three');
  perform pg_temp.denied(format('select public.vote_match_award(%L,%L)',e,three[1]));
  perform pg_temp.denied(format('select public.cheer_match_award(%L,%L,null)',e,'🔥'));
  perform pg_temp.auth_as(pg_temp.person(6));
  perform pg_temp.denied(format('select public.get_match_award(%L)',e));

  -- The nominee's own side.
  perform pg_temp.auth_as(pg_temp.person(3));
  a := public.get_match_award(e);
  perform pg_temp.ok(a->'players'='[]'::jsonb and a->'waiting'='null'::jsonb
    and a->'todo'='{"needsCard":true,"needsPlace":true}'::jsonb and (a->>'isNominated')::boolean,
    'he sees what he owes and not who else was named');
  a := public.my_match_award_todo();
  perform pg_temp.ok(a->>'eventId'=e::text and a->>'title'='مباراة 1' and (a->>'needsCard')::boolean
    and (a->>'needsPlace')::boolean and not (a->>'isOpen')::boolean
    and (a->>'deadline')::timestamptz=now()+interval '15 minutes','the app is told to bring up both steps');

  -- The minute job leaves a fresh wait alone.
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok((select closes_at='infinity' and owner_alerted_at is null from public.match_award_polls where event_id=e),
    'nothing happens before the 15 minutes');
  perform pg_temp.ok(pg_temp.pushes(1,'match_award_nominate')=0,'and he is not reminded to nominate');

  -- They save, one thing at a time.
  update public.match_award_polls set nominated_at=nominated_at-interval '4 minutes' where event_id=e;
  perform pg_temp.give_card(3);
  a := public.my_match_award_todo();
  perform pg_temp.ok(not (a->>'needsCard')::boolean and (a->>'needsPlace')::boolean,'the card is done, the place is left');
  perform pg_temp.give_place(3);
  perform pg_temp.ok(public.my_match_award_todo() is null,'he is done');
  a := public.get_match_award(e);
  perform pg_temp.ok(a->'todo'='null'::jsonb and (a->>'isNominated')::boolean,'and the page still knows he was named');
  perform pg_temp.ok((select closes_at='infinity' from public.match_award_polls where event_id=e),'the other one is still missing');
  perform pg_temp.ok(pg_temp.pushes(1,'match_award_vote')=0,'so nothing went out');
  perform pg_temp.auth_as(pg_temp.person(4));
  perform pg_temp.give_place(4);
  perform pg_temp.ok((select opened_at=now() and closes_at=now()+interval '1 hour' and owner_alerted_at is null
    from public.match_award_polls where event_id=e),'the last save opens the vote, for a full hour');
  perform pg_temp.ok((select count(*)=5 from public.match_award_voters where event_id=e)
    and pg_temp.pushes(1,'match_award_vote')=5,'and everyone who played is asked to vote');
  a := public.get_match_award(e);
  perform pg_temp.ok(a->>'status'='open' and (a->>'canVote')::boolean
    and a->'players'->0->>'portraitURL'='https://cards.test/3.png'
    and a->'players'->0->'hometown'->>'name'='ذو عين' and a->'players'->0->>'regionId'='sa-11',
    'he goes in with the card and the place he has now');
  perform public.enqueue_match_award_notifications();
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok(pg_temp.pushes(1,'match_award_vote')=5 and pg_temp.pushes(1,'match_award_waiting')=0,'the job adds nothing');
  a := public.vote_match_award(e,three[1]);
  perform pg_temp.ok(a->>'myVoteId'=three[1]::text,'and voting works');
end $$;

-- ---------------------------------------------------------------------------
-- 15 minutes, then the organizer, then 5 more
-- ---------------------------------------------------------------------------
do $$
declare a jsonb; e uuid := pg_temp.event(2); d jsonb;
begin
  update public.users set player_card_url=null,hometown_name=null,hometown_lat=null,hometown_lng=null,
    hometown_region_id=null,hometown_boundary=null where user_id in (pg_temp.person(3),pg_temp.person(4));
  perform pg_temp.give_card(4);
  perform pg_temp.auth_as(pg_temp.person(1));
  perform public.nominate_match_award(e,array[pg_temp.seat(2,2),pg_temp.seat(2,3),pg_temp.seat(2,4)],null,true);
  update public.match_award_polls set nominated_at=now()-interval '14 minutes 59 seconds' where event_id=e;
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok(pg_temp.pushes(2,'match_award_waiting')=0,'not before the 15 minutes');
  update public.match_award_polls set nominated_at=now()-interval '15 minutes 20 seconds' where event_id=e;
  perform public.enqueue_match_award_notifications();
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok(pg_temp.pushes(2,'match_award_waiting')=1,'the organizer hears it once');
  select details into d from public.push_outbox where event_id=e and type='match_award_waiting' and user_id=pg_temp.person(1);
  perform pg_temp.ok(d='{"people":[{"name":"لاعب 3","needsCard":true,"needsPlace":true},{"name":"لاعب 4","needsCard":false,"needsPlace":true}],"self":false}'::jsonb,
    'with who and what: '||d::text);
  perform pg_temp.ok((select closes_at='infinity' from public.match_award_polls where event_id=e)
    and pg_temp.pushes(2,'match_award_vote')=0,'and still no vote');
  a := public.get_match_award(e);
  perform pg_temp.ok((a->'waiting'->>'opensAt')::timestamptz=now()+interval '5 minutes','it opens five minutes after the alert');

  -- One of the two makes it after the alert. The other does not.
  perform pg_temp.give_place(4);
  perform pg_temp.ok((select closes_at='infinity' from public.match_award_polls where event_id=e),'one is still missing');
  update public.match_award_polls set owner_alerted_at=now()-interval '4 minutes' where event_id=e;
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok((select closes_at='infinity' from public.match_award_polls where event_id=e),'four minutes is not five');
  update public.match_award_polls set owner_alerted_at=now()-interval '4 minutes 58 seconds' where event_id=e;
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok((select closes_at=now()+interval '1 hour' from public.match_award_polls where event_id=e)
    and pg_temp.pushes(2,'match_award_vote')=5,'five minutes on, it goes out without him');
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok(pg_temp.pushes(2,'match_award_waiting')=1 and pg_temp.pushes(2,'match_award_vote')=5,'once');

  -- He can still turn up late.
  perform pg_temp.auth_as(pg_temp.person(3));
  a := public.my_match_award_todo();
  perform pg_temp.ok((a->>'isOpen')::boolean and (a->>'needsCard')::boolean,'late, he is still asked');
  perform pg_temp.give_card(3);
  perform pg_temp.give_place(3);
  a := public.get_match_award(e);
  perform pg_temp.ok(a->'players'->1->>'portraitURL'='https://cards.test/3.png' and a->'players'->1->'hometown'->>'name'='ذو عين',
    'and what he adds reaches the running vote');
  perform pg_temp.ok(pg_temp.pushes(2,'match_award_vote')=5,'without asking everyone again');
  perform pg_temp.ok(public.my_match_award_todo() is null,'then he is done');
  update public.match_award_polls set closes_at=now()-interval '1 minute' where event_id=e;
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok((select result_announced_at is not null from public.match_award_polls where event_id=e),'and the vote ends as usual');
end $$;

-- ---------------------------------------------------------------------------
-- When nothing is missing, or the app does not know how to wait
-- ---------------------------------------------------------------------------
do $$
declare a jsonb;
begin
  perform pg_temp.auth_as(pg_temp.person(1));
  a := public.nominate_match_award(pg_temp.event(3),array[pg_temp.seat(3,2),pg_temp.seat(3,7),pg_temp.seat(3,8)],null,true);
  perform pg_temp.ok(a->>'status'='open' and pg_temp.pushes(3,'match_award_vote')=5
    and pg_temp.pushes(3,'match_award_nominated')=0,'two ready players and a guest open it at once');

  update public.users set player_card_url=null,hometown_name=null,hometown_lat=null,hometown_lng=null,
    hometown_region_id=null,hometown_boundary=null where user_id=pg_temp.person(3);
  -- Exactly the call version 1.10 makes.
  a := public.nominate_match_award(p_event_id=>pg_temp.event(4),
    p_participant_ids=>array[pg_temp.seat(4,2),pg_temp.seat(4,3),pg_temp.seat(4,7)]);
  perform pg_temp.ok(a->>'status'='open' and pg_temp.pushes(4,'match_award_vote')=5
    and pg_temp.pushes(4,'match_award_nominated')=0 and a->'players'->1->'hometown'='null'::jsonb,'an older app opens it at once');
  perform pg_temp.auth_as(pg_temp.person(3));
  perform pg_temp.ok(public.my_match_award_todo() is null,'and nobody is asked for anything');
  perform pg_temp.ok((select count(*)=1 from pg_proc where proname='nominate_match_award'),'there is one nominate function, not two');
end $$;

-- ---------------------------------------------------------------------------
-- The organizer as a nominee, a player who leaves, a cancelled match
-- ---------------------------------------------------------------------------
do $$
declare a jsonb; d jsonb;
begin
  -- Himself, and missing both.
  perform pg_temp.auth_as(pg_temp.person(1));
  a := public.nominate_match_award(pg_temp.event(5),array[pg_temp.seat(5,1),pg_temp.seat(5,2),pg_temp.seat(5,7)],null,true);
  perform pg_temp.ok(a->'todo'='{"needsCard":true,"needsPlace":true}'::jsonb and a->'waiting'<>'null'::jsonb,'he gets both sides');
  perform pg_temp.ok(pg_temp.pushes(5,'match_award_nominated')=0,'and no push: the app is in his hand');
  perform pg_temp.ok(public.my_match_award_todo()->>'eventId'=pg_temp.event(5)::text,'his steps come up');
  update public.match_award_polls set nominated_at=now()-interval '16 minutes' where event_id=pg_temp.event(5);
  perform public.enqueue_match_award_notifications();
  select details into d from public.push_outbox where event_id=pg_temp.event(5) and type='match_award_waiting';
  perform pg_temp.ok(d='{"people":[],"self":true}'::jsonb,'he is not told his own name');
  perform pg_temp.give_card(1);
  perform pg_temp.give_place(1);
  perform pg_temp.ok((select closes_at<>'infinity' from public.match_award_polls where event_id=pg_temp.event(5)),'he opens it by finishing');

  -- A nominee who leaves the group stops holding everyone else.
  a := public.nominate_match_award(pg_temp.event(6),array[pg_temp.seat(6,2),pg_temp.seat(6,3),pg_temp.seat(6,7)],null,true);
  perform pg_temp.ok(a->>'status'='nomination','held for him');
  delete from public.workspace_members where user_id=pg_temp.person(3);
  perform public.enqueue_match_award_notifications();
  perform pg_temp.ok((select closes_at<>'infinity' and owner_alerted_at is null from public.match_award_polls where event_id=pg_temp.event(6)),
    'the next minute opens it');
  insert into public.workspace_members(workspace_id,user_id) values('75000000-0000-0000-0001-000000000001',pg_temp.person(3));

  -- A cancelled match goes nowhere, whoever saves and however long it waits.
  a := public.nominate_match_award(pg_temp.event(7),array[pg_temp.seat(7,2),pg_temp.seat(7,3),pg_temp.seat(7,7)],null,true);
  update public.events set cancelled_at=now() where id=pg_temp.event(7);
  update public.match_award_polls set nominated_at=now()-interval '1 hour',owner_alerted_at=now()-interval '40 minutes' where event_id=pg_temp.event(7);
  perform public.enqueue_match_award_notifications();
  perform pg_temp.auth_as(pg_temp.person(3));
  perform pg_temp.ok(public.my_match_award_todo() is null,'nothing is asked for a cancelled match');
  perform pg_temp.ok(pg_temp.pushes(7,'match_award_vote')=0 and pg_temp.pushes(7,'match_award_waiting')=0,'and nothing goes out');

  -- Named in two matches: finishing once finishes both.
  perform pg_temp.auth_as(pg_temp.person(1));
  perform public.nominate_match_award(pg_temp.event(8),array[pg_temp.seat(8,2),pg_temp.seat(8,3),pg_temp.seat(8,7)],null,true);
  perform public.nominate_match_award(pg_temp.event(9),array[pg_temp.seat(9,2),pg_temp.seat(9,3),pg_temp.seat(9,7)],null,true);
  perform pg_temp.give_card(3);
  perform pg_temp.give_place(3);
  perform pg_temp.ok((select count(*)=2 from public.match_award_polls where event_id in (pg_temp.event(8),pg_temp.event(9))
    and closes_at<>'infinity'),'both votes open');
end $$;

-- ---------------------------------------------------------------------------
-- An account with two profile rows is still one player
-- ---------------------------------------------------------------------------
do $$
begin
  alter table public.users drop constraint users_pkey cascade;
  insert into public.users(user_id,name,postion) values(pg_temp.person(2),'نسخة','وسط');
  perform pg_temp.ok((select count(*)=1 and bool_and(not needs_card and not needs_place)
    from public.match_award_needs('75000000-0000-0000-0001-000000000001',pg_temp.person(2))),'what one row has is not missing');
  delete from public.users where user_id=pg_temp.person(2) and name='نسخة';
end $$;

-- ---------------------------------------------------------------------------
-- Who may call what
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array['match_award_nominee_time()','match_award_last_call()','match_award_needs(uuid,uuid)',
    'match_award_missing(uuid)','open_match_award(uuid,boolean)','match_award_nominee_saved()',
    'advance_held_match_award(uuid)','enqueue_match_award_notifications()'] loop
    perform pg_temp.ok(not has_function_privilege('authenticated','public.'||f,'execute')
      and not has_function_privilege('anon','public.'||f,'execute'),f||' is the server''s alone');
  end loop;
  foreach f in array array['my_match_award_todo()','nominate_match_award(uuid,uuid[],text[],boolean)','get_match_award(uuid)'] loop
    perform pg_temp.ok(has_function_privilege('authenticated','public.'||f,'execute')
      and not has_function_privilege('anon','public.'||f,'execute'),f||' needs a signed-in player');
  end loop;
end $$;
set local role authenticated;
do $$ begin
  perform pg_temp.denied('select * from public.match_award_polls');
  perform public.my_match_award_todo();
end $$;
reset role;

-- ---------------------------------------------------------------------------
-- A failure in the award never costs a player his card
-- ---------------------------------------------------------------------------
do $$
declare e uuid := pg_temp.event(1);
begin
  update public.users set player_card_url=null where user_id=pg_temp.person(3);
  update public.match_award_polls set closes_at='infinity' where event_id=e;
  create or replace function public.open_match_award(p_event_id uuid, p_anyway boolean default false)
    returns boolean language plpgsql as 'begin raise exception ''broken''; end';
  perform pg_temp.give_card(3);
  perform pg_temp.ok((select player_card_url='https://cards.test/3.png' from public.users where user_id=pg_temp.person(3)),'his card is saved');
  perform public.enqueue_match_award_notifications();
end $$;

rollback;
