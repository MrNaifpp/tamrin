# Man-of-the-match boost

Winning man of the match lifts the winner's rating card for good, like an
in-form card.

## Rule

- Tier on the overall shown just before the award (peer average plus every
  bonus already earned): up to 78 is +4, 79 to 88 is +2, 89 and up is +1.
- The bonus goes on each of the six attributes (football's six, or
  volleyball's six). The position weights sum to 1, so the overall rises by
  the same amount. Nothing passes 99, and nothing is lowered (a 100 with no
  bonus still reads 100).
- Awards stack: each one tiers on the boosted overall, and bonuses add up.
- A new award always lands above the last award's card: at least that overall
  + 1, capped at 99. If peer ratings pulled the base down since, this award's
  bonus grows to get there (still one amount on every attribute).
- Peer ratings keep moving the base; the bonus sits on top.

Chains: 82 → 84 → 86 → 88 → 90 → 91; 70 → 74 → 78 → 82 → 84; 88 → 90 → 91.
After 82 → 84, a drop to a 70 base (shown 72) makes the next award +13 → 85.

## Storage

`match_award_boosts`, one row per poll (`event_id`, the poll's key): workspace,
player, sport, bonus, overall before, overall after. Keyed like ratings, per
(workspace, player), plus the workspace's sport. No foreign key to the poll, so
deleting the match keeps the boost. RPC-only, like the rating tables.

## Where

- Recorded by `record_match_award_boost(event_id)`, from the trigger
  `match_award_boost_on_announce` when `announce_match_award` writes the winner.
  Idempotent; takes the same per-player advisory lock as the submit RPCs.
  Skipped for a guest, a winner nobody has rated, a cancelled match, or a group
  whose sport has no ratings.
- Applied in `get_player_rating`, `get_volleyball_rating`, and through them
  `submit_player_rating` / `submit_volleyball_rating`. The change indicator now
  records displayed overalls, and the award is recorded there as a movement.
  `mine` (the caller's own rating) is unchanged.
- `get_match_award` returns `winnerBoost` (`bonus`, `overallBefore`,
  `overallAfter`) once the result is revealed. The walkout's rating beat rolls
  to the old overall, then climbs to the new one with a small `+N` under it.

## Client

`MatchAwardBoost` (Sirr/features/home/MatchAwardBoost.swift) mirrors the rule
for the DEBUG fixtures, which compute ratings locally. The demo's winner gets
the boost on his walkout card and, for fixture players, in
`debugRatingSummary`.

## Not done

- No backfill: awards announced before this migration do not boost.
- The walkout still reads the football rating RPC whatever the group's sport.
