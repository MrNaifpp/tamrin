# OpenAI Player Portraits Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the player card's fake 30 s wait with a real OpenAI studio portrait (3 tries, server-enforced), share it with teammates, and make a goal-celebration man-of-the-match image for each winner.

**Architecture:** One Supabase edge function `player-portrait` holds the OpenAI key. Card requests come from the app (user JWT), create a job row, and run OpenAI in the background; the app polls the job, cuts the player out with Vision, frames it with the existing placement step, and uploads the final card PNG. Award requests come from the database (`pg_net`, shared secret) when the vote is announced; viewers' phones cut out and frame the award image.

**Tech Stack:** Postgres (Supabase migrations, pg_net, vault, Storage), Deno edge function (OpenAI Images edit API), SwiftUI iOS 26 (supabase-swift, Vision).

**Spec:** `docs/superpowers/specs/2026-12-09-openai-player-portraits-design.md`

## Global Constraints

- Work on branch `feat/openai-integration` (from staging `3249e907`) in `~/Documents/tamrin-designer-ui`. The MyFatoorah edits that were here are in stash `myfatoorah-wip-2026-12-09-before-openai` (SHA `f3555069`); restore with `git stash apply f3555069` on `feat/myfatoorah-apple-pay`, never `pop`.
- Never commit `Sirr.xcodeproj/project.pbxproj`, `Config/Base.xcconfig` or `Sirr/core/supabase/SupabaseEnvironment.swift` sandbox pins.
- Sandbox project only (`kpcdinxusxycenfnitjc`). Never `db push` prod. Prod rollout is a separate manual step, not in this plan.
- Try limit is `player_card_attempt_limit()` = 3 (already in `20260901100000_player_card.sql`). Do not hard-code 3 anywhere else.
- `OPENAI_API_KEY` and `OPENAI_IMAGE_MODEL` are function secrets. Pick the model from the live OpenAI docs/pricing at build time; request size `1024x1536`, quality `high`, output `png`.
- The player's original photo is never stored by us. Generated card results live privately until he saves.
- Public images use `cacheControl: "31536000"` and a `?v=<unix>` version stamp on the stored URL (egress rule, see `AuthService.uploadAvatar`).
- Every user-facing string goes in `Sirr/Localizable.xcstrings` with Arabic and English.
- No simulator runs. Swift verification = Debug build; Naif tests on device.
- Deno tests run in Docker: `PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH" docker run --rm -v "$PWD/supabase/functions:/w" -w /w denoland/deno:latest test -A player-portrait/`
- SQL tests run on a local migrated database: `psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -v ON_ERROR_STOP=1 -f supabase/tests/player_portraits_test.sql` (style of `supabase/tests/match_awards_test.sql`: `begin; … rollback;`, `pg_temp.mvp_auth`, `pg_temp.mvp_assert`, `pg_temp.mvp_denied`). Local `db reset` is broken: apply the new migration file onto the existing local schema, don't re-run all migrations.

## Review Focus

1. **App closed or offline mid-generation** → on next open of the card page he gets the finished portrait, not a lost try. (Task 6: resume test step.)
2. **Double tap / two devices starting at once** → one running job, one try used. (Task 1: `begin_player_card_job` returns the running job.)
3. **OpenAI refuses or times out** → try comes back, job `failed`, app says "try again". (Task 1 + Task 3 tests.)
4. **Player writes `player_card_attempts = 0` through the users table** → ignored. (Task 1 test.)
5. **Vote closes before `announce_match_award` runs (up to 1 min) or award job still running** → status `announcing`, walkout not played yet; after 3 min it reveals anyway. (Task 2 test.)

---

### Task 1: Card jobs in the database

**Files:**
- Create: `supabase/migrations/20261209100000_player_portraits.sql`
- Create: `supabase/tests/player_portraits_test.sql`

**Interfaces:**
- Produces:
  - table `public.player_portrait_jobs(id uuid pk default gen_random_uuid(), user_id uuid not null references auth.users, kind text not null check (kind in ('card','award')), event_id uuid null references public.events, status text not null default 'running' check (status in ('running','done','failed')), source_url text, result_path text, error text, created_at timestamptz default now(), finished_at timestamptz)`; unique `(event_id) where kind='award'`; RLS on, select policy `user_id = auth.uid()`, no client writes.
  - `begin_player_card_job(p_user_id uuid) returns jsonb` → `{"status":"started","job_id":…,"attempts_left":n}` | `{"status":"running","job_id":…,"attempts_left":n}` (a `running` card job younger than 5 minutes exists; no try claimed) | `{"status":"no_attempts","attempts_left":0}`. Calls `claim_player_card_attempt`. Service-role only.
  - `finish_player_portrait_job(p_job_id uuid, p_result_path text, p_error text) returns void` → sets `done`/`failed`, `finished_at`; for `kind='card'` and `p_error is not null` gives the try back (`player_card_attempts = greatest(player_card_attempts - 1, 0)`). Service-role only. Idempotent: a job not `running` is left alone.
  - Trigger `users_guard_player_card` (before update on `public.users`): when `auth.role() = 'authenticated'`, keeps `OLD.player_card_attempts`; sets `player_card_generated_at = now()` when `player_card_url` changes.
  - Storage buckets: `player-portraits-private` (private; owner select + delete where `split_part(lower(name),'/',1) = auth.uid()::text`), `player-cards` (public read; owner insert/update only on `lower(name) = auth.uid()::text || '/card.png'`).

- [ ] **Step 1: Write the failing SQL tests** in `player_portraits_test.sql`:
  - `begin_player_card_job` 3× (finishing each job `done` between calls) → `started` with `attempts_left` 2, 1, 0; 4th → `no_attempts`.
  - second call while a job is `running` → `status = 'running'`, same `job_id`, `player_card_attempts` unchanged.
  - `finish_player_portrait_job(job, null, 'openai_error')` → job `failed`, attempts back by 1; calling it again changes nothing.
  - as `authenticated`: `update public.users set player_card_attempts = 0 where user_id = auth.uid()` → value unchanged; setting `player_card_url` → `player_card_generated_at` is set.
  - as `authenticated`: `mvp_denied('select public.begin_player_card_job(...)')`, `mvp_denied('select public.finish_player_portrait_job(...)')`, `mvp_denied('insert into public.player_portrait_jobs ...')`; select sees only own jobs.
- [ ] **Step 2: Run the tests**, expect FAIL (`function begin_player_card_job does not exist`).
- [ ] **Step 3: Write the migration** with the objects above. `revoke all … from public, anon, authenticated` on both functions. Bucket inserts `on conflict (id) do nothing`; policies `drop … if exists` then `create`, as in `20260815100000_avatar_storage_policies.sql`. End with `notify pgrst, 'reload schema';`.
- [ ] **Step 4: Apply the migration locally and run the tests**, expect no `FAIL`.
- [ ] **Step 5: Commit** `feat(db): player portrait jobs, try refunds and card buckets`.

### Task 2: Award jobs and the "announcing" state

**Files:**
- Create: `supabase/migrations/20261209110000_match_award_portraits.sql`
- Modify: `supabase/tests/player_portraits_test.sql` (append)

**Interfaces:**
- Consumes: `player_portrait_jobs` (Task 1).
- Produces:
  - `post_player_portrait(p_job_id uuid) returns void`: like `post_refund` in `20260922110000_refund_triggers.sql`; vault names `player_portrait_url`, `player_portrait_secret`; body `{"job_id": …}`; returns quietly when the URL secret is missing.
  - `announce_match_award(p_event_id)` re-issued whole (latest body: `20261016100000_match_award_walkout.sql:47`) plus: winner candidate with `user_id` not null and `coalesce(c.portrait_url, u.player_card_url)` not null → insert `kind='award'` job (`source_url` = that URL, `on conflict do nothing`) and `perform post_player_portrait(job.id)`.
  - `get_match_award(p_event_id)` re-issued whole (latest body: `20261203100000_match_award_opens_at_the_end.sql:9`) with: `status = 'announcing'` when closed and (`result_announced_at is null` or an award job is `running` and `now() < result_announced_at + interval '3 minutes'`); in that state `winnerId`, `totalVotes`, `votes` stay null; new key `winnerAwardImageURL` = job `result_path` when `done`, else null.

- [ ] **Step 1: Append failing tests:** closed poll not yet announced → `announcing`; after announce with a winner who has a card → one `award` job, `announcing`; job `done` → `closed`, `winnerAwardImageURL` set; job `running` with `result_announced_at` 4 minutes ago → `closed`, URL null; guest winner or winner without portrait → no job and `closed` right after announce; announce twice → still one job.
- [ ] **Step 2: Run**, expect FAIL.
- [ ] **Step 3: Write the migration.** Keep both re-issued bodies identical to the latest ones apart from the additions (diff them before committing).
- [ ] **Step 4: Apply and run** `player_portraits_test.sql` and `match_awards_test.sql`; both pass.
- [ ] **Step 5: Commit** `feat(db): man-of-the-match portrait job and announcing state`.

### Task 3: `player-portrait` edge function

**Files:**
- Create: `supabase/functions/player-portrait/prompts.ts`, `openai.ts`, `handler.ts`, `index.ts`, `handler_test.ts`, `openai_test.ts`
- Modify: `supabase/functions/.env.example` (add `OPENAI_API_KEY`, `OPENAI_IMAGE_MODEL`, `PLAYER_PORTRAIT_SECRET`)

**Interfaces:**
- Consumes: `begin_player_card_job`, `finish_player_portrait_job` (Task 1), `post_player_portrait` body (Task 2).
- Produces (HTTP):
  - Card: `POST` with user JWT, `content-type: image/jpeg`, body = photo bytes (≤ 4 MB) → `202 {"status":"started"|"running","job_id","attempts_left"}` | `409 {"status":"no_attempts","attempts_left":0}` | `401` | `413`.
  - Award: `POST` with `Authorization: Bearer <PLAYER_PORTRAIT_SECRET>`, JSON `{"job_id"}` → `202`.
- `openai.ts`: `editImage(args: { apiKey: string; model: string; prompt: string; image: Uint8Array; mime: string }): Promise<Uint8Array>` → `POST https://api.openai.com/v1/images/edits` multipart (`model`, `image[]`, `prompt`, `size=1024x1536`, `quality=high`, `output_format=png`), returns decoded `data[0].b64_json`; throws `OpenAIError(status, message)` otherwise.
- `handler.ts`: `makeHandler(deps)` with deps `getUserId`, `rpc`, `loadJob(id)`, `fetchImage(url)`, `editImage`, `upload(bucket, path, bytes, contentType, cacheControl)`, `removeOldResults(userId, keepJobId)`, `background(p: Promise<void>)` (index wires `EdgeRuntime.waitUntil`), `sharedSecret`, `model`.
- Card background work: `editImage(CARD_PROMPT)` → upload `player-portraits-private/<uid>/<job_id>.png` → `removeOldResults` → `finish(job, path, null)`; any throw → `finish(job, null, message)`.
- Award background work: load job (must be `kind='award'`, `running`), `fetchImage(source_url)`, `editImage(AWARD_PROMPT)`, one retry on failure → upload `player-cards/<uid>/award-<event_id>.png` (public, 1-year cache) → `finish(job, "<public url>?v=<unix>", null)`; second failure → `finish(job, null, message)`.

- [ ] **Step 1: Write `prompts.ts`** with the exact copy below (it is fixed by Naif; do not reword):
  - `CARD_PROMPT` = Naif's card prompt verbatim (Appendix A).
  - `AWARD_PROMPT` = Appendix A with the **Composition** and **Expression** sections replaced, and **Pose**, **Sweat** and one **Rules** line added, as in the spec's "Man-of-the-match prompt" block.
- [ ] **Step 2: Write failing tests** (`handler_test.ts`, `openai_test.ts`, style of `create-payment/handler_test.ts`):
  - `rejects a missing or bad JWT` → 401; `rejects a photo over 4 MB` → 413 and no rpc call.
  - `no tries left` → 409 `{status:"no_attempts",attempts_left:0}` and `editImage` never called.
  - `running job is returned, not restarted` → 202 `status:"running"`, `editImage` not called.
  - `started job runs OpenAI with CARD_PROMPT and stores privately` → after awaiting `background`, upload path `player-portraits-private/user-1/<job>.png`, finish called with that path.
  - `OpenAI failure finishes the job with an error` → finish `(job, null, msg)`.
  - `award needs the shared secret` → 401 with a user JWT; `award retries once then fails`; `award uploads public with cache and version stamp`.
  - `editImage sends multipart with size 1024x1536 and decodes b64_json`; `editImage throws OpenAIError on 400` (mock `fetch`).
- [ ] **Step 3: Run**, expect FAIL (module not found).
- [ ] **Step 4: Implement** `openai.ts`, `handler.ts`, `index.ts` (wiring as in `create-payment/index.ts`; admin client for rpc/storage/jobs).
- [ ] **Step 5: Run tests**, expect PASS.
- [ ] **Step 6: Commit** `feat(fn): player-portrait edge function`.

### Task 4: Deploy to sandbox and one real run

**Files:** none committed (secrets and vault only).

- [ ] **Step 1:** Apply Task 1 + 2 migrations to sandbox via the SQL editor (give Naif paste-ready SQL; don't query with the CLI keychain token).
- [ ] **Step 2:** Naif sets secrets on sandbox: `OPENAI_API_KEY`, `OPENAI_IMAGE_MODEL`, `PLAYER_PORTRAIT_SECRET`; vault `player_portrait_url` (= function URL) and `player_portrait_secret`.
- [ ] **Step 3:** `supabase functions deploy player-portrait --project-ref kpcdinxusxycenfnitjc`.
- [ ] **Step 4:** One card run with a test account via `curl` (JWT + a JPEG) → `202`; job turns `done` within ~2 minutes; download the private result and look at it with Naif. Tune prompt wording if the face drifts (commit as `chore(fn): tune portrait prompts`).
- [ ] **Step 5:** One award run: insert an award job by hand for that account and `select post_player_portrait(id)` → public image appears; look at it with Naif.

### Task 5: App service, consent and cutout

**Files:**
- Create: `Sirr/core/supabase/PlayerPortraitService.swift`
- Create: `Sirr/features/home/PlayerPortraitCutout.swift`
- Create: `Sirr/features/home/PlayerPortraitConsentView.swift`
- Modify: `Sirr/Localizable.xcstrings`, `Sirr/PrivacyInfo.xcprivacy` (photos collected, linked, purpose app functionality; note third-party AI processing)

**Interfaces:**
- Produces:
  - `struct PlayerPortraitJob: Decodable { let id: UUID; let status: Status; let resultPath: String?; let error: String?; enum Status: String, Decodable { case running, done, failed } }`
  - `enum PlayerPortraitStart { case started(jobID: UUID, attemptsLeft: Int); case noAttempts }`
  - `@MainActor final class PlayerPortraitService` (`init(client: SupabaseClient)`):
    - `attemptsLeft() async throws -> Int` (rpc `player_card_attempts_left`)
    - `start(jpeg: Data) async throws -> PlayerPortraitStart` (functions invoke `player-portrait`; `started` and `running` both map to `.started`)
    - `job(_ id: UUID) async throws -> PlayerPortraitJob` (select from `player_portrait_jobs`)
    - `latestUnsavedJob() async throws -> PlayerPortraitJob?` (newest card job of the user that is `running`, or `done` with `finished_at` later than his `users.player_card_generated_at` (or that is null); saving sets `player_card_generated_at` through the Task 1 trigger, which retires the job). Add `finishedAt: Date?` to `PlayerPortraitJob`.
    - `result(_ job: PlayerPortraitJob) async throws -> Data` (download from `player-portraits-private`)
    - `discardResult(_ job: PlayerPortraitJob) async` (storage remove; errors logged, not thrown)
    - `publishCard(png: Data, userId: UUID) async throws -> String` (upload `player-cards/<uid lowercased>/card.png`, upsert, 1-year cache, update `users.player_card_url` to public URL + `?v=<unix>`, return it)
  - `enum PlayerPortraitCutout { static func cutout(_ image: UIImage) throws -> UIImage }` (`VNGenerateForegroundInstanceMaskRequest`, all instances, not cropped to extent, transparent PNG-ready result; throws when no instance found)
  - `enum PlayerPortraitConsent { static func isGiven(for userId: UUID) -> Bool; static func give(for userId: UUID) }` (UserDefaults key `playerPortraitConsent.<uuid>`)
  - `PlayerPortraitConsentView(onAgree: () -> Void, onCancel: () -> Void)`: says the photo is sent to OpenAI to make the portrait and isn't kept by Tamrin; buttons Agree / Not now. Same visual style as `PlayerCardPage` instructions (dark, Tamrin fonts, white capsule button).

- [ ] **Step 1: Implement** the three files.
- [ ] **Step 2: Build** `xcodebuild -project Sirr.xcodeproj -scheme Sirr -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` → `BUILD SUCCEEDED`. If new files aren't picked up, the project isn't folder-synced: add them in Xcode but still don't commit `project.pbxproj`; tell Naif.
- [ ] **Step 3: Commit** (Swift files, strings, PrivacyInfo only) `feat(app): portrait service, consent and cutout`.

### Task 6: Wire the card page

**Files:**
- Modify: `Sirr/features/home/PlayerCardPage.swift`

**Interfaces:**
- Consumes: Task 5 service, cutout, consent.

- [ ] **Step 1:** Remove `delay` and the `Task.sleep`. In `.task(id: photoItem)`: load data → downsize with `PlayerCardLibrary.decode` → JPEG 0.85 → `service.start` → `.noAttempts` shows the "no tries left" message and returns to `.photo`; `.started` stores `jobID` and polls `service.job` every 4 s until `done`/`failed` (cancellable).
- [ ] **Step 2:** On `done`: `service.result` → `UIImage` → `PlayerPortraitCutout.cutout` → existing `accept`-style framing (`PlayerPortraitLayout.detect`/`centered`) → `.result`. On `failed`: back to `.photo`, message "We couldn't make your portrait. Your try wasn't used. Try again.".
- [ ] **Step 3:** Before opening the picker, if `!PlayerPortraitConsent.isGiven(for:)`, show `PlayerPortraitConsentView`; agree → give + open picker.
- [ ] **Step 4:** On `.photo` show "Tries left: N" from `attemptsLeft()`; when 0, hide the pick-photo action and show "You've used your 3 tries" (number from the server value, not a literal).
- [ ] **Step 5:** On appear: `latestUnsavedJob()`; running → go to `.processing` and poll; done → load it straight into `.result` (resume test: start a job, kill the app, reopen the card page → result appears without a new try).
- [ ] **Step 6:** In `finish()`: after the local save, `publishCard(png:userId:)` then `discardResult(job)`. Upload failure keeps the local card and shows "Saved on your phone; we'll share it with your team when you're online." with a retry on next save.
- [ ] **Step 7:** Update the file header comment (no longer a stand-in). Build → `BUILD SUCCEEDED`.
- [ ] **Step 8: Commit** `feat(app): real OpenAI portrait on the player card`.

### Task 7: Teammates see the card

**Files:**
- Modify: `Sirr/core/supabase/EventService.swift` (participant row ~line 240: add `playerCardUrl` ↔ `player_card_url`)
- Modify: `Sirr/features/home/MockHomeFeed.swift` (`FeedMember`: add `var playerCardURL: String?`, filled from the row)
- Modify: `Sirr/features/home/PlayerDetailsSheet.swift:258` (no local portrait and `member.playerCardURL` present → `AsyncImage` into `PlayerCardThumbnail` with the same arguments)

- [ ] **Step 1: Implement.** Local portrait still wins for the player himself.
- [ ] **Step 2: Build** → `BUILD SUCCEEDED`.
- [ ] **Step 3: Commit** `feat(app): show teammates' player cards`.

### Task 8: Man-of-the-match image and announcing state in the app

**Files:**
- Modify: `Sirr/core/supabase/MatchAwardService.swift` (`MatchAward.Status` add `announcing`; `var winnerAwardImageURL: String?`)
- Create: `Sirr/features/home/MatchAwardWalkout/AwardPortraitLoader.swift`
- Modify: `Sirr/features/home/MatchAwardWalkout/MatchAwardPlayerCard.swift` (style `.award` + award URL → loader image first)
- Modify: `Sirr/features/home/MatchAwardFlowView.swift`, `Sirr/features/home/MatchAwardEntryView.swift` (`announcing` state)
- Modify: `Sirr/Localizable.xcstrings`

**Interfaces:**
- Produces: `@MainActor enum AwardPortraitLoader { static func portrait(for url: URL) async -> UIImage? }` → download, `PlayerPortraitCutout.cutout`, `PlayerPortraitLayout.detect`, then render with the placement zoom scaled by 0.85 so the raised fist fits; cached in memory and in `Caches/AwardPortraits/<sha of url>.png`; `nil` on any failure (caller falls back to the normal portrait).

- [ ] **Step 1:** `announcing`: entry title "Announcing the man of the match…", flow shows a waiting state (no votes, no winner) and refetches every 10 s; switches to the existing `closed` path when the status changes. `.announcing` never triggers the walkout or marks it as seen.
- [ ] **Step 2:** Loader + card wiring. Fallback order: award image → local/remote card portrait → existing fallback.
- [ ] **Step 3: Build** → `BUILD SUCCEEDED`.
- [ ] **Step 4: Commit** `feat(app): man-of-the-match portrait and announcing state`.

### Task 9: Docs and hand-over

**Files:**
- Modify: `docs/PLAYER_CARD_PROTOTYPE.md` (no longer a stand-in: real generation, 3 tries, consent, sharing), `docs/MAN_OF_THE_MATCH.md` (the "no paid image generation" line, award image, announcing state, new vault secrets and deploy order).

- [ ] **Step 1:** Update both docs (Arabic, like the existing text).
- [ ] **Step 2:** Run all Deno tests and both SQL test files once more; all pass.
- [ ] **Step 3: Commit** `docs: OpenAI portraits`.
- [ ] **Step 4:** Hand over to Naif for device testing on a sandbox build: consent → 3 tries → kill app mid-wait → teammate sees card → man-of-the-match with "announcing" then walkout with the celebration image. Remind: website privacy policy line (tamrin-landing-page repo) and prod rollout are separate.

---

## Appendix A: Card prompt (verbatim from Naif)

```
Use the uploaded image(s) only as a facial identity reference.

Ignore the original lighting, pose, background, camera angle, and clothing from the input images. Extract only the person's facial identity and reconstruct it in a new professional football-style media portrait.

Create a bright, clean, professional sports studio portrait similar to official player profile photos used by football clubs and league websites.

Composition:
Centered portrait, framed from mid-torso to slightly above the head. The subject faces forward with squared shoulders. Eye-level camera perspective using an 85mm portrait lens look.

Expression:
Natural, confident, friendly expression with a subtle relaxed smile. The portrait should feel welcoming and professional.

Lighting:
Use bright high-key studio lighting similar to professional sports media day photography.

– soft frontal key light illuminating the entire face
– balanced fill lighting to eliminate heavy shadows
– gentle rim light behind shoulders for separation
– even illumination across the face and jersey
– bright and lively atmosphere

Avoid dramatic lighting, deep shadows, or cinematic darkness.

Background:
Clean bright studio background with a soft light gradient (light gray, off-white, or very light neutral tone). The background should feel fresh and modern.

Clothing:
Dress the subject in a neutral dark-gray athletic sports shirt with no logos or branding. Modern breathable sports fabric texture.

Facial accuracy:
Reconstruct the person’s facial identity with extremely high fidelity to the reference photos. Preserve bone structure, eyes, nose, mouth, facial hair, and proportions. Maintain natural skin texture and realistic details.

Color grading:
Bright, clean professional sports portrait color grading with natural skin tones and soft contrast. The image should feel vibrant, polished, and professional.

Quality:
Ultra-high resolution (4K or higher). Extremely sharp focus on the eyes and face with natural photographic detail.

Rules:
Use the reference images only to reconstruct the person's face. Do not copy lighting, pose, colors, or clothing from the original photos.
The final result should look like an official player portrait photographed in a professional studio.
bright high-key sports studio photography, clean commercial lighting, friendly professional athlete portrait
```
