-- A push about a person says who he is.
--
-- The app shows his picture on it, and the words begin with his name: send-push
-- does both for any row that carries actor_id. Nine kinds carried it already
-- (member_registered and the others about the roster and the group). The rest
-- said «لاعب» or «المشرف», though somebody was behind every one of them:
--
--   * whoever made the call, for the twelve kinds named below: the player who
--     says he has paid, the organizer who confirms it, whoever reacted;
--   * the player who paid by card. Moyasar makes that call, not him;
--   * the one nominee a vote is waiting for. The minute job makes that call.
--
-- It is filled in here, as the row is written, and not in the dozen functions
-- that write one: none of them changes, the money ones least of all.
--
-- Nothing new is told to anyone. The app already shows the group who
-- registered, who reacted and who cheered, and the organizer who owes. The
-- kinds left out are left out on purpose: waitlist_promoted never says who gave
-- up the seat, and match_award_result never says who won.
--
-- Any order with send-push. An older one has no words for these names and
-- ignores them; a newer one without this file words those kinds without a name.

create or replace function public.name_who_is_behind_push()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.actor_id is not null then return new; end if;

  new.actor_id := case
    when new.type in (
      'registration_requested', 'registration_accepted', 'registration_reacted',
      'payment_submitted', 'payment_declared', 'payment_confirmed', 'payment_rejected',
      'payment_reminder', 'lineup_thought_reacted', 'lineup_thought_replied',
      'match_award_nominated', 'match_award_cheered'
    ) then auth.uid()
    -- settle_payment stamps paid_at in this same transaction, so now() finds
    -- the payment it has just settled and no other.
    when new.type = 'payment_paid' then (
      select p.user_id from public.payments p
      where p.event_id = new.event_id and p.status = 'paid' and p.paid_at = now()
      limit 1
    )
    when new.type = 'match_award_waiting' then (
      select min(m.user_id::text)::uuid from public.match_award_missing(new.event_id) m
      having count(*) = 1
    )
  end;

  -- Nobody is told about himself: an organizer may be his own nominee.
  if new.actor_id = new.user_id then new.actor_id := null; end if;
  return new;
end;
$$;

revoke all on function public.name_who_is_behind_push() from public, anon, authenticated;

drop trigger if exists trg_name_who_is_behind_push on public.push_outbox;
create trigger trg_name_who_is_behind_push
  before insert on public.push_outbox
  for each row execute function public.name_who_is_behind_push();
