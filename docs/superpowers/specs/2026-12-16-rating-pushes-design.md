# Rating pushes

Three pushes that send people back to the player ratings. Migration
`supabase/migrations/20261216120000_rating_pushes.sql`, copy in
`supabase/functions/send-push/copy.ts`, tests in
`supabase/tests/rating_pushes_test.sql` and `send-push/copy_test.ts`.

None of them names a rater. Ratings stay anonymous: the only person a push
names is the player being rated (`actor_id`), never who rated him or what he
gave.

## The three

| Kind | When | Who hears it | Title | Body |
|---|---|---|---|---|
| `rating_momentum` | A rating write (football or volleyball) leaves 3 or more teammates who rated or re-rated the same player in the last 24 hours | Every member of the group except the player and anyone who rated him in those 24 hours | «فلان عليه زخم تقييمات 🔥» | «الشباب في {المجموعة} قاعدين يقيّمونه اليوم. وش تقييمك أنت؟» |
| `match_award_rerate` | 10 minutes after the man of the match is announced (`match_award_polls.result_announced_at`) | Every member of the group except the winner, organizer included | «فلان رجل المباراة 🏆» | «بعد المستوى اللي قدّمه في {التمرين}، ودّك تغيّر تقييمه؟» |
| `rating_reminder` | Daily at 16:00 UTC (19:00 Riyadh), for a member who has written no rating in 14 days | That member | «من زمان ما قيّمت ⭐» | «ودّك تاخذ لفّة على الشباب في {المجموعة}؟ تقييمك يفرق معهم.» |

## Rules

**Momentum.** A trigger on `player_ratings` and `volleyball_ratings` (after
insert or update). A rating row is one per (group, rater, player) and both
submit RPCs skip a write that changes nothing, so rows of that player with
`updated_at` in the last 24 hours are distinct teammates. The raters of those
24 hours are left out because they made the momentum. At most once per player
per group per 7 days (`rating_momentum_marks`).

**Man of the match.** Cron `match-award-rerate`, every minute. Picks polls
announced between 10 and 60 minutes ago with `rerate_pushed_at` null, marks
them, and sends unless the winner is a guest, has left the group, has no
position in the group's sport (`is_ratable_in_workspace`), or the match was
cancelled. The 60 minute ceiling keeps a deploy from reaching back into old
matches. A unique index on `push_outbox(event_id, type, user_id)` for this kind
makes retries harmless.

**Reminder.** Cron `rating-reminders`. A member qualifies when he has no
rating with `updated_at` in the last 14 days (never rated counts), joined the
group at least 14 days ago, the group plays football or volleyball, and an
exercise of the group ended in the last 14 days with at least one other
member seated. One push per person, about the group whose exercise ended last.
At most once per 14 days per person (`rating_reminder_marks`).

## Where a tap lands

The app opens `event_id` and nothing else, so every row carries an exercise.
`match_award_rerate` carries the match. The other two carry
`rating_push_event_id`: the group's latest ended exercise, preferring one the
rated player held a seat in, then the group's next exercise. The reminder
carries the exercise that qualified him. `rating_momentum` and
`rating_reminder` also carry `workspace_id` for the group name; that adds
`workspace_id` to the APNs payload, which only makes an open app refresh.

## Local preview (DEBUG, no backend)

`-demoPush rating_momentum`, `-demoPush match_award_rerate`,
`-demoPush rating_reminder`. The wording is a copy in
`HomeDebugMemberFixture+PushPreview.swift`; change `copy.ts` first.

## Rollout

Deploy `send-push` first, then apply the migration. A kind the function has no
copy for is recorded failed and never retried.
