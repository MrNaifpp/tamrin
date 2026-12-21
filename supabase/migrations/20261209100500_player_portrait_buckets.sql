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
