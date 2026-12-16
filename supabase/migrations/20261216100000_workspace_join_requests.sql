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
