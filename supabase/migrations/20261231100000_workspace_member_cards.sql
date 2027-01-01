-- The member list opens anyone's player card, not only a registered player's.
--
-- A session's roster has always carried player_card_url, so a card opened from
-- the exercise page and nowhere else: get_workspace never sent it, and a
-- member may read no users row but their own. The card is already shown to the
-- whole group on every roster they appear in, so this hides nothing less.
--
-- Everything else is 20260820110000_workspace_color.sql unchanged. An app from
-- before this ignores the new key, and an app from after it copes without.

create or replace function public.get_workspace(p_workspace_id uuid)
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
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;

  return (
    select json_build_object(
      'workspace', row_to_json(w),
      'members', (
        select coalesce(json_agg(json_build_object(
          'user_id', m.user_id,
          'display_name', coalesce(usr.name, au.email),
          'avatar_url', usr.avatar_url,
          'player_card_url', usr.player_card_url,
          'postion', usr.postion,
          'joined_at', m.joined_at,
          'is_owner', m.user_id = w.owner_id
        ) order by (m.user_id = w.owner_id) desc, m.joined_at asc), '[]'::json)
        from public.workspace_members m
        left join public.users usr on usr.user_id = m.user_id
        left join auth.users au on au.id = m.user_id
        where m.workspace_id = w.id
      )
    )
    from public.workspaces w
    where w.id = p_workspace_id
  );
end;
$$;

revoke execute on function public.get_workspace(uuid) from public, anon;
grant execute on function public.get_workspace(uuid) to authenticated;

notify pgrst, 'reload schema';
