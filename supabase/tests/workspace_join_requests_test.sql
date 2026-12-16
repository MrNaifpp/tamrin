-- Joining a group by its admin's approval (20261216100000). Local stack only:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/workspace_join_requests_test.sql
-- Everything runs in one transaction and rolls back.

begin;

-- One transaction means one now(). Wherever an order or an age matters below
-- (oldest request first, the hour between two rings), the row is aged by hand.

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

-- Pushes of one type about one group, to one recipient.
create or replace function pg_temp.join_pushes(p_workspace_id uuid, p_user_id uuid, p_type text)
returns int
language sql as $$
  select count(*)::int from public.push_outbox
  where workspace_id = p_workspace_id and user_id = p_user_id and type = p_type;
$$;

-- How many times one person's asking rang the admin.
create or replace function pg_temp.rings(p_workspace_id uuid, p_actor_id uuid)
returns int
language sql as $$
  select count(*)::int from public.push_outbox
  where workspace_id = p_workspace_id
    and actor_id = p_actor_id
    and type = 'workspace_join_requested';
$$;

-- Where one person's request stands: 'pending', 'declined', or null for none.
create or replace function pg_temp.request_status(p_workspace_id uuid, p_user_id uuid)
returns text
language sql as $$
  select status from public.workspace_join_requests
  where workspace_id = p_workspace_id and user_id = p_user_id;
$$;

insert into auth.users (id, email) values
  ('4d000000-0000-0000-0000-000000000001', 'join-owner@test.local'),
  ('4d000000-0000-0000-0000-000000000002', 'join-member@test.local'),
  ('4d000000-0000-0000-0000-000000000003', 'join-fahd@test.local'),
  ('4d000000-0000-0000-0000-000000000004', 'join-salem@test.local'),
  ('4d000000-0000-0000-0000-000000000005', 'join-nasser@test.local'),
  ('4d000000-0000-0000-0000-000000000006', 'join-turki@test.local'),
  ('4d000000-0000-0000-0000-000000000007', 'join-majed@test.local'),
  ('4d000000-0000-0000-0000-000000000008', 'join-rakan@test.local');

insert into public.users (user_id, name) values
  ('4d000000-0000-0000-0000-000000000001', 'مشرف المجموعة'),
  ('4d000000-0000-0000-0000-000000000002', 'عضو قديم'),
  ('4d000000-0000-0000-0000-000000000003', 'فهد'),
  ('4d000000-0000-0000-0000-000000000004', 'سالم'),
  ('4d000000-0000-0000-0000-000000000005', 'ناصر'),
  ('4d000000-0000-0000-0000-000000000006', 'تركي'),
  ('4d000000-0000-0000-0000-000000000007', 'ماجد'),
  ('4d000000-0000-0000-0000-000000000008', 'راكان');

do $$
declare
  O      constant uuid := '4d000000-0000-0000-0000-000000000001'; -- owns both groups
  M      constant uuid := '4d000000-0000-0000-0000-000000000002'; -- a member from before the switch
  FAHD   constant uuid := '4d000000-0000-0000-0000-000000000003'; -- asks, is accepted
  SALEM  constant uuid := '4d000000-0000-0000-0000-000000000004'; -- asks, is rejected, later added by hand
  NASSER constant uuid := '4d000000-0000-0000-0000-000000000005'; -- asks, withdraws, asks again
  TURKI  constant uuid := '4d000000-0000-0000-0000-000000000006'; -- waiting when the group reopens
  MAJED  constant uuid := '4d000000-0000-0000-0000-000000000007'; -- rejected when the group reopens
  RAKAN  constant uuid := '4d000000-0000-0000-0000-000000000008'; -- asks, then deletes his account
  v_open_ws uuid;
  v_open_code text;
  v_ws uuid;
  v_code text;
  v_next uuid;
  v_req_fahd uuid;
  v_req_salem uuid;
  v_result json;
  v_list json;
  v_mine jsonb;
  v_row public.push_outbox;
  v_count int;
begin
  insert into public.workspaces (name, owner_id) values ('مجموعة مفتوحة', O)
  returning id, invite_code into v_open_ws, v_open_code;
  insert into public.workspace_members (workspace_id, user_id) values (v_open_ws, O);

  insert into public.workspaces (name, owner_id) values ('مجموعة بموافقة', O)
  returning id, invite_code into v_ws, v_code;
  insert into public.workspace_members (workspace_id, user_id) values (v_ws, O), (v_ws, M);

  -- -------------------------------------------------------------------
  -- 1. A group nobody touched is open, and its link is still a key.
  -- -------------------------------------------------------------------
  if (select join_policy from public.workspaces where id = v_open_ws) is distinct from 'open' then
    raise exception 'FAIL: a new group is not open by default';
  end if;

  perform pg_temp.set_auth(FAHD);
  v_result := public.get_workspace_by_invite(v_open_code);
  if v_result->>'join_policy' is distinct from 'open'
     or v_result->>'my_request_status' is not null
     or (v_result->>'is_member')::boolean is distinct from false then
    raise exception 'FAIL: the open preview was %', v_result;
  end if;

  v_result := public.join_workspace(v_open_code);
  if v_result->>'status' is distinct from 'joined'
     or (v_result->>'workspace_id')::uuid is distinct from v_open_ws
     or not public.is_workspace_member(v_open_ws, FAHD) then
    raise exception 'FAIL: the open join answered %', v_result;
  end if;
  -- No request. Since 20261217100000 the owner hears about the join, once.
  if exists (select 1 from public.workspace_join_requests where workspace_id = v_open_ws)
     or pg_temp.join_pushes(v_open_ws, O, 'member_joined_workspace') <> 1
     or exists (select 1 from public.push_outbox
                where workspace_id = v_open_ws and type <> 'member_joined_workspace') then
    raise exception 'FAIL: an open join left a request behind, or did not tell the owner once';
  end if;

  -- -------------------------------------------------------------------
  -- 2. The switch is the owner's, and takes only its two values.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(M);
  begin
    perform public.set_workspace_join_policy(v_ws, 'approval');
    raise exception 'FAIL: a member changed who can join';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;

  perform pg_temp.set_auth(O);
  begin
    perform public.set_workspace_join_policy(v_ws, 'invite_only');
    raise exception 'FAIL: an unknown join policy was saved';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;

  v_result := public.set_workspace_join_policy(v_ws, 'approval');
  if v_result->>'join_policy' is distinct from 'approval'
     or (v_result->>'pending_join_requests')::int is distinct from 0
     or (v_result->>'id')::uuid is distinct from v_ws then
    raise exception 'FAIL: saving the switch answered %', v_result;
  end if;

  -- -------------------------------------------------------------------
  -- 3. The link now sends a request. Nothing is joined, and the answer
  --    carries no workspace_id: builds already in the field read only that
  --    key and would take its presence for a join.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(FAHD);
  v_result := public.get_workspace_by_invite(v_code);
  if v_result->>'join_policy' is distinct from 'approval'
     or v_result->>'my_request_status' is not null
     or (v_result->>'is_member')::boolean is distinct from false then
    raise exception 'FAIL: the approval preview was %', v_result;
  end if;

  v_result := public.join_workspace(v_code);
  if v_result->>'status' is distinct from 'requested'
     or (v_result::jsonb) ? 'workspace_id' then
    raise exception 'FAIL: asking to join answered %', v_result;
  end if;
  if public.is_workspace_member(v_ws, FAHD)
     or pg_temp.request_status(v_ws, FAHD) is distinct from 'pending' then
    raise exception 'FAIL: asking made a member, or left no waiting row';
  end if;

  -- The admin is told once, by name, about this group. No session is on the
  -- calendar yet, so the tap has nowhere to land.
  select * into v_row from public.push_outbox
  where workspace_id = v_ws and type = 'workspace_join_requested';
  if pg_temp.join_pushes(v_ws, O, 'workspace_join_requested') <> 1
     or v_row.user_id is distinct from O
     or v_row.actor_id is distinct from FAHD
     or v_row.event_id is not null then
    raise exception 'FAIL: the request pushed %', row_to_json(v_row);
  end if;

  -- Opening the link again asks nothing new and rings nobody twice.
  v_result := public.join_workspace(v_code);
  select count(*) into v_count from public.workspace_join_requests
  where workspace_id = v_ws and user_id = FAHD;
  if v_result->>'status' is distinct from 'requested'
     or v_count <> 1
     or pg_temp.rings(v_ws, FAHD) <> 1 then
    raise exception 'FAIL: asking twice answered %, with % rows', v_result, v_count;
  end if;
  v_result := public.get_workspace_by_invite(v_code);
  if v_result->>'my_request_status' is distinct from 'pending' then
    raise exception 'FAIL: the preview forgot the waiting request: %', v_result;
  end if;

  -- -------------------------------------------------------------------
  -- 4. With sessions on the calendar the push lands on the nearest one
  --    that is published, not cancelled and not over.
  -- -------------------------------------------------------------------
  insert into public.events (workspace_id, creator_id, name, start_date, published_at)
  values (v_ws, O, 'تمرين فات', now() - interval '2 days', now() - interval '5 days');
  insert into public.events (workspace_id, creator_id, name, start_date, published_at, cancelled_at)
  values (v_ws, O, 'تمرين ملغى', now() + interval '1 day', now(), now());
  insert into public.events (workspace_id, creator_id, name, start_date, published_at)
  values (v_ws, O, 'مسودة', now() + interval '1 day', null);
  insert into public.events (workspace_id, creator_id, name, start_date, published_at)
  values (v_ws, O, 'تمرين بعيد', now() + interval '9 days', now());
  insert into public.events (workspace_id, creator_id, name, start_date, published_at)
  values (v_ws, O, 'تمرين الخميس', now() + interval '3 days', now())
  returning id into v_next;

  perform pg_temp.set_auth(SALEM);
  v_result := public.join_workspace(v_code);
  select * into v_row from public.push_outbox
  where workspace_id = v_ws and type = 'workspace_join_requested' and actor_id = SALEM;
  if v_result->>'status' is distinct from 'requested'
     or v_row.user_id is distinct from O
     or v_row.event_id is distinct from v_next then
    raise exception 'FAIL: the second request pushed %', row_to_json(v_row);
  end if;

  -- -------------------------------------------------------------------
  -- 5. The owner reads who is waiting, oldest first. Nobody else reads
  --    the list or answers it.
  -- -------------------------------------------------------------------
  update public.workspace_join_requests
  set created_at = now() - interval '1 hour'
  where workspace_id = v_ws and user_id = FAHD;

  perform pg_temp.set_auth(O);
  v_list := public.get_workspace_join_requests(v_ws);
  if json_array_length(v_list) <> 2
     or (v_list->0->>'user_id')::uuid is distinct from FAHD
     or (v_list->1->>'user_id')::uuid is distinct from SALEM
     or v_list->0->>'display_name' is distinct from 'فهد' then
    raise exception 'FAIL: the waiting list was %', v_list;
  end if;
  v_req_fahd := (v_list->0->>'id')::uuid;
  v_req_salem := (v_list->1->>'id')::uuid;

  perform pg_temp.set_auth(M);
  begin
    perform public.get_workspace_join_requests(v_ws);
    raise exception 'FAIL: a member read the waiting list';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  begin
    perform public.respond_workspace_join_request(v_req_fahd, true);
    raise exception 'FAIL: a member answered a join request';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;

  perform pg_temp.set_auth(FAHD);
  begin
    perform public.respond_workspace_join_request(v_req_fahd, true);
    raise exception 'FAIL: a waiting person accepted himself';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  if pg_temp.request_status(v_ws, FAHD) is distinct from 'pending'
     or public.is_workspace_member(v_ws, FAHD) then
    raise exception 'FAIL: a refused answer still changed the request';
  end if;

  -- -------------------------------------------------------------------
  -- 6. The count rides on get_my_workspaces: the owner's alone, 0 for a
  --    member, and no sign of the group for somebody still waiting. Every
  --    column the app already reads is still there.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(O);
  select t.elem into v_mine
  from jsonb_array_elements(public.get_my_workspaces()::jsonb) as t(elem)
  where (t.elem->>'id')::uuid = v_ws;
  if v_mine->>'join_policy' is distinct from 'approval'
     or (v_mine->>'pending_join_requests')::int is distinct from 2
     or (v_mine->>'member_count')::int is distinct from 2
     or not (v_mine ?& array['id', 'name', 'owner_id', 'invite_code', 'image_url',
                             'symbol', 'sport', 'color', 'created_at', 'member_count']) then
    raise exception 'FAIL: the owner''s group read %', v_mine;
  end if;

  perform pg_temp.set_auth(M);
  select t.elem into v_mine
  from jsonb_array_elements(public.get_my_workspaces()::jsonb) as t(elem)
  where (t.elem->>'id')::uuid = v_ws;
  if v_mine->>'join_policy' is distinct from 'approval'
     or (v_mine->>'pending_join_requests')::int is distinct from 0 then
    raise exception 'FAIL: a member''s group read %', v_mine;
  end if;

  perform pg_temp.set_auth(FAHD);
  if exists (
    select 1
    from jsonb_array_elements(public.get_my_workspaces()::jsonb) as t(elem)
    where (t.elem->>'id')::uuid = v_ws
  ) then
    raise exception 'FAIL: a waiting person already sees the group';
  end if;

  -- -------------------------------------------------------------------
  -- 7. Accept: a member and nothing more, the row gone, and he is told.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(O);
  v_result := public.respond_workspace_join_request(v_req_fahd, true);
  if v_result->>'status' is distinct from 'accepted'
     or not public.is_workspace_member(v_ws, FAHD)
     or pg_temp.request_status(v_ws, FAHD) is not null then
    raise exception 'FAIL: accepting answered %', v_result;
  end if;

  select * into v_row from public.push_outbox
  where workspace_id = v_ws and type = 'workspace_join_accepted';
  if pg_temp.join_pushes(v_ws, FAHD, 'workspace_join_accepted') <> 1
     or v_row.actor_id is distinct from O
     or v_row.event_id is distinct from v_next then
    raise exception 'FAIL: accepting pushed %', row_to_json(v_row);
  end if;

  -- He registers himself: being let into the group seats him nowhere.
  if exists (select 1 from public.event_participants where user_id = FAHD) then
    raise exception 'FAIL: accepting a join request took a seat';
  end if;

  -- Answered already, here or on another device, is not an error.
  v_result := public.respond_workspace_join_request(v_req_fahd, false);
  if v_result->>'status' is distinct from 'not_found'
     or not public.is_workspace_member(v_ws, FAHD) then
    raise exception 'FAIL: a second answer got %', v_result;
  end if;

  -- -------------------------------------------------------------------
  -- 8. Reject: silent, kept as declined, and the link stops asking.
  -- -------------------------------------------------------------------
  v_result := public.respond_workspace_join_request(v_req_salem, false);
  if v_result->>'status' is distinct from 'declined'
     or public.is_workspace_member(v_ws, SALEM)
     or pg_temp.request_status(v_ws, SALEM) is distinct from 'declined' then
    raise exception 'FAIL: rejecting answered %', v_result;
  end if;
  if exists (select 1 from public.push_outbox where workspace_id = v_ws and user_id = SALEM) then
    raise exception 'FAIL: a rejection sent a push';
  end if;
  if json_array_length(public.get_workspace_join_requests(v_ws)) <> 0 then
    raise exception 'FAIL: a declined request is still on the waiting list';
  end if;

  perform pg_temp.set_auth(SALEM);
  v_result := public.join_workspace(v_code);
  if v_result->>'status' is distinct from 'declined'
     or (v_result::jsonb) ? 'workspace_id'
     or pg_temp.request_status(v_ws, SALEM) is distinct from 'declined'
     or pg_temp.rings(v_ws, SALEM) <> 1 then
    raise exception 'FAIL: asking again after a no answered %', v_result;
  end if;
  v_result := public.get_workspace_by_invite(v_code);
  if v_result->>'my_request_status' is distinct from 'declined' then
    raise exception 'FAIL: the preview hid the no: %', v_result;
  end if;

  -- A declined row is not his to remove: that would be a way to ask again.
  v_result := public.withdraw_workspace_join_request(v_ws);
  if v_result->>'status' is distinct from 'not_found'
     or pg_temp.request_status(v_ws, SALEM) is distinct from 'declined' then
    raise exception 'FAIL: a declined request was withdrawn: %', v_result;
  end if;

  -- The admin's second thoughts find nothing left to answer.
  perform pg_temp.set_auth(O);
  v_result := public.respond_workspace_join_request(v_req_salem, true);
  if v_result->>'status' is distinct from 'not_found'
     or public.is_workspace_member(v_ws, SALEM) then
    raise exception 'FAIL: a declined request was answered again: %', v_result;
  end if;

  -- -------------------------------------------------------------------
  -- 9. Withdraw takes the request back. Asking again inside the hour
  --    makes a new row without ringing the admin again; an hour on it is
  --    news once more.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(NASSER);
  perform public.join_workspace(v_code);
  v_result := public.withdraw_workspace_join_request(v_ws);
  if v_result->>'status' is distinct from 'withdrawn'
     or pg_temp.request_status(v_ws, NASSER) is not null then
    raise exception 'FAIL: withdrawing answered %', v_result;
  end if;

  v_result := public.join_workspace(v_code);
  if v_result->>'status' is distinct from 'requested'
     or pg_temp.request_status(v_ws, NASSER) is distinct from 'pending'
     or pg_temp.rings(v_ws, NASSER) <> 1 then
    raise exception 'FAIL: asking again after a withdrawal: %, % rings',
      v_result, pg_temp.rings(v_ws, NASSER);
  end if;

  update public.push_outbox
  set created_at = now() - interval '2 hours'
  where workspace_id = v_ws and actor_id = NASSER and type = 'workspace_join_requested';
  perform public.withdraw_workspace_join_request(v_ws);
  perform public.join_workspace(v_code);
  if pg_temp.rings(v_ws, NASSER) <> 2 then
    raise exception 'FAIL: a request an hour later rang % times in all',
      pg_temp.rings(v_ws, NASSER);
  end if;

  -- -------------------------------------------------------------------
  -- 10. Somebody the admin adds himself never waits: becoming a member by
  --     any road clears the request, a declined one included. Inside, the
  --     link is a key again whatever the switch says.
  -- -------------------------------------------------------------------
  insert into public.workspace_members (workspace_id, user_id)
  values (v_ws, NASSER), (v_ws, SALEM);
  if pg_temp.request_status(v_ws, NASSER) is not null
     or pg_temp.request_status(v_ws, SALEM) is not null then
    raise exception 'FAIL: a member still has a join request';
  end if;

  perform pg_temp.set_auth(SALEM);
  v_result := public.join_workspace(v_code);
  if v_result->>'status' is distinct from 'joined'
     or (v_result->>'workspace_id')::uuid is distinct from v_ws then
    raise exception 'FAIL: a member opening the link got %', v_result;
  end if;

  -- -------------------------------------------------------------------
  -- 11. delete_account keeps the auth row, so no cascade clears a deleted
  --     person's request. The trigger on users.deleted_at does.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(RAKAN);
  perform public.join_workspace(v_code);
  if pg_temp.request_status(v_ws, RAKAN) is distinct from 'pending' then
    raise exception 'FAIL: setup, the leaving account has no waiting request';
  end if;
  update public.users set deleted_at = now() where user_id = RAKAN;
  if pg_temp.request_status(v_ws, RAKAN) is not null then
    raise exception 'FAIL: a deleted account is still waiting to join';
  end if;

  -- -------------------------------------------------------------------
  -- 12. Back to open: whoever is waiting is let in and told, a declined
  --     row is dropped, and the link is a key again for him as for anybody.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(TURKI);
  perform public.join_workspace(v_code);
  perform pg_temp.set_auth(MAJED);
  perform public.join_workspace(v_code);
  perform pg_temp.set_auth(O);
  perform public.respond_workspace_join_request(
    (select id from public.workspace_join_requests
      where workspace_id = v_ws and user_id = MAJED),
    false
  );
  if pg_temp.request_status(v_ws, TURKI) is distinct from 'pending'
     or pg_temp.request_status(v_ws, MAJED) is distinct from 'declined' then
    raise exception 'FAIL: setup, one waiting and one declined were expected';
  end if;

  v_result := public.set_workspace_join_policy(v_ws, 'open');
  if v_result->>'join_policy' is distinct from 'open'
     or (v_result->>'pending_join_requests')::int is distinct from 0 then
    raise exception 'FAIL: going back to open answered %', v_result;
  end if;
  if not public.is_workspace_member(v_ws, TURKI)
     or pg_temp.join_pushes(v_ws, TURKI, 'workspace_join_accepted') <> 1 then
    raise exception 'FAIL: the waiting person was not let in and told';
  end if;
  if public.is_workspace_member(v_ws, MAJED)
     or exists (select 1 from public.push_outbox where workspace_id = v_ws and user_id = MAJED) then
    raise exception 'FAIL: going back to open let a declined person in';
  end if;
  if exists (select 1 from public.workspace_join_requests where workspace_id = v_ws) then
    raise exception 'FAIL: requests outlived the switch back to open';
  end if;

  select t.elem into v_mine
  from jsonb_array_elements(public.get_my_workspaces()::jsonb) as t(elem)
  where (t.elem->>'id')::uuid = v_ws;
  if v_mine->>'join_policy' is distinct from 'open'
     or (v_mine->>'pending_join_requests')::int is distinct from 0 then
    raise exception 'FAIL: the reopened group read %', v_mine;
  end if;

  perform pg_temp.set_auth(MAJED);
  v_result := public.join_workspace(v_code);
  if v_result->>'status' is distinct from 'joined'
     or not public.is_workspace_member(v_ws, MAJED) then
    raise exception 'FAIL: the open link refused a once-declined person: %', v_result;
  end if;

  -- -------------------------------------------------------------------
  -- 13. An unknown code is still refused by the name the app translates.
  -- -------------------------------------------------------------------
  begin
    perform public.join_workspace('nosuchcode00');
    raise exception 'FAIL: an unknown invite code was accepted';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    if sqlerrm <> 'Invalid invite link' then
      raise exception 'FAIL: an unknown code raised «%»', sqlerrm;
    end if;
  end;

  -- -------------------------------------------------------------------
  -- 14. Nothing reads the table directly, and the helpers that answer for
  --     any group are not the client's to call.
  -- -------------------------------------------------------------------
  if not (select relrowsecurity from pg_class
          where oid = 'public.workspace_join_requests'::regclass)
     or exists (select 1 from pg_policies
                where schemaname = 'public' and tablename = 'workspace_join_requests') then
    raise exception 'FAIL: workspace_join_requests is open outside its RPCs';
  end if;
  if has_function_privilege('authenticated', 'public.next_workspace_event_id(uuid)', 'execute')
     or has_function_privilege(
          'authenticated',
          'public.admit_workspace_join_request_internal(uuid, uuid, uuid)',
          'execute')
     or has_function_privilege('anon', 'public.join_workspace(text)', 'execute')
     or has_function_privilege('anon', 'public.get_workspace_join_requests(uuid)', 'execute') then
    raise exception 'FAIL: a helper or an anonymous caller can reach the join RPCs';
  end if;

  raise notice 'PASS: workspace_join_requests';
end;
$$;

rollback;
