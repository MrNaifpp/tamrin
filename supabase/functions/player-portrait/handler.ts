// Makes OpenAI player portraits. Two callers:
//
// - The app, with the player's JWT and his photo as the body: a card portrait.
//   begin_player_card_job spends one of his three tries (or hands back the job
//   already running); OpenAI runs in the background and the result goes to a
//   private bucket. The app polls the job row and picks it up, even after it
//   was closed mid-wait. A failed job gives the try back in the database.
// - The database (post_player_portrait), with the shared secret and a job id:
//   a man-of-the-match image made from the winner's card, stored publicly.
//
// The OpenAI key never leaves this function. The photo is never stored.
import { corsHeaders, json } from "../_shared/cors.ts";
import { AWARD_PROMPT, CARD_PROMPT } from "./prompts.ts";

export const MAX_PHOTO_BYTES = 4 * 1024 * 1024;
const PHOTO_TYPES = ["image/jpeg", "image/png", "image/webp"];
const PRIVATE_BUCKET = "player-portraits-private";
const PUBLIC_BUCKET = "player-cards";
const YEAR = "31536000";

export type Job = {
  id: string;
  user_id: string;
  kind: "card" | "award";
  event_id: string | null;
  status: "running" | "done" | "failed";
  source_url: string | null;
};

export type BeginResult = {
  status: "started" | "running" | "no_attempts";
  job_id?: string;
  attempts_left: number;
};

export type Deps = {
  sharedSecret: string;
  /// Public URL prefix of the player-cards bucket; an award source must be
  /// `<prefix><winner's user id>/…`. player_card_url is player-writable, so
  /// anything else could make the server fetch any URL.
  cardSourcePrefix: string;
  now(): number;
  getUserId(authHeader: string | null): Promise<string | null>;
  beginCardJob(userId: string): Promise<BeginResult>;
  finishJob(jobId: string, resultPath: string | null, error: string | null): Promise<void>;
  loadJob(jobId: string): Promise<Job | null>;
  fetchImage(url: string): Promise<{ bytes: Uint8Array; mime: string }>;
  editImage(args: { prompt: string; image: Uint8Array; mime: string }): Promise<Uint8Array>;
  upload(
    bucket: string, path: string, bytes: Uint8Array,
    opts: { contentType: string; cacheControl?: string },
  ): Promise<void>;
  publicUrl(bucket: string, path: string): string;
  removeOldResults(userId: string, keepJobId: string): Promise<void>;
  background(work: Promise<void>): void;
};

const reason = (e: unknown) => (e instanceof Error ? e.message : String(e)).slice(0, 300);
/// A retry only if the first try left enough of the wall clock for another.
const RETRY_BUDGET_MS = 100_000;

export function makeHandler(deps: Deps) {
  async function runCard(userId: string, jobId: string, image: Uint8Array, mime: string) {
    try {
      const png = await deps.editImage({ prompt: CARD_PROMPT, image, mime });
      const path = `${userId}/${jobId}.png`;
      await deps.upload(PRIVATE_BUCKET, path, png, { contentType: "image/png" });
      // Earlier unsaved results are of no use once a newer one exists.
      await deps.removeOldResults(userId, jobId).catch(() => {});
      await deps.finishJob(jobId, path, null);
    } catch (e) {
      await deps.finishJob(jobId, null, reason(e));
    }
  }

  async function runAward(job: Job) {
    try {
      if (!job.source_url!.startsWith(`${deps.cardSourcePrefix}${job.user_id}/`)) {
        throw new Error("source is not the winner's card");
      }
      const source = await deps.fetchImage(job.source_url!);
      const edit = () => deps.editImage({ prompt: AWARD_PROMPT, image: source.bytes, mime: source.mime });
      const started = deps.now();
      // One retry, time permitting: nobody is waiting to tap "try again" for a winner.
      const png = await edit().catch((e) => {
        if (deps.now() - started > RETRY_BUDGET_MS) throw e;
        return edit();
      });
      const path = `${job.user_id}/award-${job.event_id}.png`;
      await deps.upload(PUBLIC_BUCKET, path, png, { contentType: "image/png", cacheControl: YEAR });
      const url = `${deps.publicUrl(PUBLIC_BUCKET, path)}?v=${Math.floor(deps.now() / 1000)}`;
      await deps.finishJob(job.id, url, null);
    } catch (e) {
      await deps.finishJob(job.id, null, reason(e));
    }
  }

  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

    const auth = req.headers.get("authorization");
    const type = (req.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();

    if (type === "application/json") {
      if (!deps.sharedSecret || auth !== `Bearer ${deps.sharedSecret}`) {
        return json({ error: "unauthorized" }, 401);
      }
      const body = await req.json().catch(() => ({}));
      const jobId = typeof body?.job_id === "string" ? body.job_id : null;
      if (!jobId) return json({ error: "job_id required" }, 400);
      const job = await deps.loadJob(jobId);
      if (!job) return json({ error: "job not found" }, 404);
      if (job.kind !== "award" || job.status !== "running" || !job.source_url) {
        return json({ error: "job is not a running award" }, 409);
      }
      deps.background(runAward(job));
      return json({ status: "started", job_id: job.id }, 202);
    }

    const userId = await deps.getUserId(auth);
    if (!userId) return json({ error: "unauthorized" }, 401);
    if (!PHOTO_TYPES.includes(type)) return json({ error: "send a JPEG, PNG or WebP photo" }, 415);
    const image = new Uint8Array(await req.arrayBuffer());
    if (image.byteLength === 0) return json({ error: "photo required" }, 400);
    if (image.byteLength > MAX_PHOTO_BYTES) return json({ error: "photo too large" }, 413);

    const begun = await deps.beginCardJob(userId);
    if (begun.status === "no_attempts") {
      return json({ status: "no_attempts", attempts_left: 0 }, 409);
    }
    if (begun.status === "started") {
      deps.background(runCard(userId, begun.job_id!, image, type));
    }
    return json({ status: begun.status, job_id: begun.job_id, attempts_left: begun.attempts_left }, 202);
  };
}
