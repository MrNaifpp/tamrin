# OpenAI player portraits — design

Date: 2026-12-09 · Branch: `feat/openai-integration` (from staging `3249e907`)

## Intent

Players get a real, polished card. Two moments use OpenAI image editing:

1. **Player card.** When a player adds his photo for his card, OpenAI turns it
   into a clean studio portrait (Naif's prompt below) before the card is shown.
   3 tries per player, then the last result is final.
2. **Man of the match.** When a player wins, OpenAI makes a special winner image
   with a second prompt (similar to the first, Naif will supply the changes).
   Once per win.

Teammates see the result: the card portrait fills `users.player_card_url`, which
rosters and the man-of-the-match screens already read but nothing fills today.

## What exists today (on this branch)

- **Database, already built for this** (`20260901100000_player_card.sql`):
  `users.player_card_url`, `player_card_generated_at`, `player_card_attempts`;
  `player_card_attempt_limit()` = 3; `claim_player_card_attempt(user_id)`
  (atomic, service-role only, returns allowed / used / left);
  `player_card_attempts_left()` for the app. `get_event_participants` and the
  match-award RPCs already return `player_card_url` as `portraitURL`.
- **App flow, built with a fake wait** (`PlayerCardPage.swift`): intro → photo
  picker → 30 s `Task.sleep` "generating" → result → placement (zoom/move,
  Vision face framing, `PlayerPortraitLayout`, 1600×2200 8:11 canvas) → save PNG
  locally (`PlayerCardLibrary`, per account) → preview + share. The picked photo
  stands in for the generation result; it expects a **transparent** cutout. See
  `docs/PLAYER_CARD_PROTOTYPE.md`.
- **Server → edge function pattern:** `pg_net` `net.http_post` with the vault
  secret (`push_outbox` trigger, refund triggers).
- **Man of the match:** `enqueue_match_award_notifications()` runs every minute
  (pg_cron) and calls `announce_match_award(event_id)` for polls past
  `closes_at`. Tables `match_award_polls`, `match_award_candidates`, …
  Walkout plays once per event per device; falls back to a name + neutral
  icon card when there is no portrait.
- No OpenAI code anywhere. Edge functions: payments + `send-push`.

## Goals

- Real OpenAI portraits replace the fake wait, with the 3-try limit enforced on
  the server.
- The OpenAI key never ships in the app.
- Teammates see a player's card portrait (roster sheet, nominations, walkout).
- Winner gets a man-of-the-match image made once, automatically.

## Non-goals

- Charging players for portraits.
- Video, animated cards, or more than one style.
- Background jobs with a push for the card (the player waits on screen).
- Changing the card design, rating numbers or the walkout animation.

## Anti-goals (a failure even if it works)

- A portrait that doesn't look like the player.
- A way to get more than 3 card generations (reinstall, second device, calling
  the function directly).
- The OpenAI key or the player's original selfie stored anywhere public.
- A failed OpenAI call that eats one of his 3 tries.

## Constraints

- Two Supabase projects: sandbox (Debug) and prod (Release). Build and test on
  sandbox only; prod deploy is a separate, manual step. Never `db push` prod.
- Edge function wall clock: OpenAI image edits can take up to ~2 minutes.
- Generated images are large; serve from Storage with long cache, like avatars
  (egress lesson from Sep 2026).
- `project.pbxproj` is never committed.

## Approaches

1. **Server function holds the key (chosen).** App sends the photo to a new
   edge function; it claims a try, calls OpenAI, stores the image, fills the
   URL. Key stays server-side, limit can't be bypassed, matches the payment
   functions. Cost: one function, one migration, app wiring.
2. **App calls OpenAI directly.** Key ships in the app and the limit is
   client-side. Rejected.
3. **Option 1 in the background with a push when ready.** Player can leave the
   app. More moving parts for a one-time ~1 minute wait. Deferred.

Naif picked option 1.

## Design

### Prompts

- **Card prompt:** Naif's prompt, verbatim, stored in the function
  (`supabase/functions/player-portrait/prompts.ts`). Asks for a light-gray
  studio background.
- **Man-of-the-match prompt:** Naif's card prompt with two changes he asked
  for: the player **raises his hand like he just scored a goal** and is
  **sweating**. Same file. The sections that change (everything else is the
  card prompt word for word):

  > Composition: Centered portrait, framed from the waist to well above the
  > raised hand, so the whole arm and hand are inside the frame. Eye-level
  > camera perspective using an 85mm portrait lens look.
  >
  > Pose: Goal celebration. The subject raises one arm high in the air, fist
  > clenched, like a footballer who has just scored, chest out and body full of
  > energy.
  >
  > Expression: Joyful, fired-up goal-celebration expression, big smile or
  > shouting in celebration, eyes full of excitement.
  >
  > Sweat: Visible natural sweat on the forehead, temples, neck and arms, with
  > slightly damp hair and a light sheen on the skin, as right after a hard
  > match. Realistic, not exaggerated.
  >
  > Rules (added line): The face must stay the same person as the reference;
  > the pose, expression and sweat must not change facial identity.

  Final wording is tuned on sandbox with real images before shipping.

### Model

OpenAI Images **edit** endpoint with the current GPT image model. Exact model,
quality and size are picked at build time from the live OpenAI docs and pricing
page (sources disagree on which models still support transparent output and on
price). Portrait size (e.g. 1024×1536), high quality, PNG.

### Background (builder's call, recorded here)

The card needs a transparent cutout. We keep Naif's gray studio background in
the prompt and **cut the player out on the phone with Vision**
(`VNGenerateForegroundInstanceMaskRequest`, iOS 17+), which works on any model
and is free. A plain gray studio background is the easiest case for it.

### Consent (required)

Before the first photo goes out, a one-time consent screen says the photo is
sent to OpenAI to make the portrait, and asks him to agree (App Review
guideline 5.1.2(i): disclose and get permission before sharing personal data
with a third-party AI). Agreement saved per account. The website privacy
policy (in the separate `tamrin-landing-page` repo) gets a matching line; that
is a separate small change.

### Card flow (job-based, builder's call)

A plain wait-for-the-answer request loses a paid image if the app is closed,
the connection drops, or the gateway cuts the request (~150 s). So:

1. Player picks a photo (unchanged). App downsizes it (existing
   `PlayerCardLibrary.decode`, max 1600 px) and JPEG-encodes it.
2. App calls edge function `player-portrait` (`kind: "card"`) with the JWT and
   the image. Screen shows the existing generating state, now real, plus
   "tries left: N" from `player_card_attempts_left()` before he starts.
3. Function: verify the JWT → `claim_player_card_attempt(uid)`; not allowed →
   409 with `attempts_left: 0`. Allowed → create a `player_portrait_jobs` row
   (id, user_id, kind, status, result_path, error, created_at), return its id
   at once, and run the OpenAI call in the background (`EdgeRuntime.waitUntil`).
4. OpenAI fails (error, timeout, safety refusal) → job `failed` and the try is
   given back (new `refund_player_card_attempt(uid)`, service-role only, never
   below 0). App shows the error with "try again".
5. Success → the **generated** image is saved privately
   (`player-portraits-private/<uid>/<job>.png`, owner-read only, deleted after
   he saves or when he starts a new one). The selfie is never stored.
6. App polls the job (every few seconds, and again on return to the app), so a
   closed app or dropped connection picks up the finished portrait later. Only
   one running job per player.
7. App downloads the result, cuts out the player (Vision), runs the existing placement step, saves
   locally (unchanged), then uploads the final 8:11 PNG to Storage bucket
   `player-cards/<uid>/card.png` (public read, owner write, same policy shape
   as `avatars`), and sets `player_card_url` + `player_card_generated_at`
   (cache-busting query on the URL). Placement again later = re-upload, no try.
8. Each new result replaces the old one only when he saves it; cancelling keeps
   his current card (as the prototype does). No picking among older results.
9. Tries left 0 → the "new photo" button is gone; he can still re-adjust
   placement of his current portrait.
10. Prototype cards already on testers' phones stay local and are not uploaded;
    their server counter is untouched, so they start with 3 tries.

Why the app uploads the final PNG, not the function: the placement step and the
cutout happen on the phone, and the card that teammates see must match his.

### Man-of-the-match flow

1. `announce_match_award(event_id)` decides the winner (unchanged). New: if the
   winner has an account and a `player_card_url`, insert a job row
   (same `player_portrait_jobs` table, `kind = 'award'`, with event_id) and fire `player-portrait` (`kind: "award"`, event_id) via
   `pg_net` with the vault secret.
2. Function loads the job, fetches the winner's `player_card_url` image as the
   face reference, calls OpenAI with the award prompt, uploads to
   `player-cards/<uid>/award-<event_id>.png`, marks the job done. One attempt
   plus one retry on failure; then `failed`. No user tries involved.
3. `get_match_award` returns `winnerAwardImageURL` when the job is done.
4. The award image is a **new photo in the green card's photo spot** (Naif:
   "make it same"), not a full poster. Each viewer's phone cuts it out with
   Vision and frames it with `PlayerPortraitLayout`, scaled down so the raised
   fist stays inside the card. Cached after the first cutout.
5. Walkout uses that image when present; otherwise his normal card portrait;
   otherwise the existing fallback.
6. **Reveal waits for the image (builder's call, Naif can change):** the
   result stays "announcing…" until the award job is done or failed, at most
   3 minutes after closing; then it shows with whatever is ready. This way
   teammates don't use up their one-time walkout before the image exists.
7. Guest winners (no account) and winners with no card: no job, no wait.

### Security

- `OPENAI_API_KEY` as a Supabase function secret, per project.
- `kind: "card"` requires a user JWT. `kind: "award"` requires the service-role
  bearer (only the database calls it).
- Request size cap on the uploaded photo (e.g. 4 MB after downsizing).
- `claim_player_card_attempt` stays revoked from `authenticated`.
- **Gap to close:** the users-table policy "Users can update own row" lets a
  player write his own `player_card_attempts` (reset to 0) and
  `player_card_generated_at`. Lock those columns from `authenticated` (column
  privileges or a trigger). `player_card_url` stays writable by the owner (the
  app uploads the final card), like `avatar_url`. The app updates the users row
  one field at a time today, so this doesn't break existing saves; verify.

### Privacy

- The original photo goes app → our function → OpenAI and is not stored by us.
  Note OpenAI's API data retention in the privacy policy / PrivacyInfo update.
- Card portraits are public-read URLs (unguessable path not required; same as
  avatars).

### Testing

- Edge function: Deno tests (via the Docker deno image) for claim/refund
  branches, auth for each `kind`, size cap, OpenAI error → refund, with OpenAI
  mocked.
- SQL test: refund never goes below 0; job row created only for account
  winners with a card; `get_match_award` exposes the URL only when done.
- One real end-to-end run on sandbox with a real key (costs a few images).
- Naif tests the app on device; no simulators.

## Left to the builder

- Exact OpenAI model / size / quality after checking live docs and price.
- Base64 response vs signed URL to the app, if response size is a problem.
- Exact wording of the generating, error and "tries left" texts (Arabic +
  English in `Localizable.xcstrings`).

## Open

- Nothing blocking. Prompt wording gets tuned on sandbox.
