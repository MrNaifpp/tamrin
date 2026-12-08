import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { editImage } from "./openai.ts";
import { type BeginResult, type Job, makeHandler } from "./handler.ts";

// Supabase's runtime keeps the worker alive for promises handed to waitUntil,
// so OpenAI can finish after the app has its 202.
declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void };

const url = Deno.env.get("SUPABASE_URL")!;
const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const apiKey = Deno.env.get("OPENAI_API_KEY")!;
const model = Deno.env.get("OPENAI_IMAGE_MODEL")!;

const MAX_SOURCE_BYTES = 10 * 1024 * 1024;

Deno.serve(makeHandler({
  sharedSecret: Deno.env.get("PLAYER_PORTRAIT_SECRET") ?? "",
  cardSourcePrefix: `${url}/storage/v1/object/public/player-cards/`,
  now: () => Date.now(),
  async getUserId(auth) {
    if (!auth) return null;
    const asUser = createClient(url, anon, { global: { headers: { Authorization: auth } } });
    const { data } = await asUser.auth.getUser();
    return data.user?.id ?? null;
  },
  async beginCardJob(userId) {
    const { data, error } = await admin.rpc("begin_player_card_job", { p_user_id: userId });
    if (error) throw error;
    return data as BeginResult;
  },
  async finishJob(jobId, resultPath, error) {
    const { error: e } = await admin.rpc("finish_player_portrait_job", {
      p_job_id: jobId, p_result_path: resultPath, p_error: error,
    });
    if (e) throw e;
  },
  async loadJob(jobId) {
    const { data } = await admin.from("player_portrait_jobs")
      .select("id, user_id, kind, event_id, status, source_url").eq("id", jobId).maybeSingle();
    return (data as Job | null) ?? null;
  },
  async fetchImage(source) {
    const res = await fetch(source, { signal: AbortSignal.timeout(20_000) });
    if (!res.ok) throw new Error(`card image returned ${res.status}`);
    if (Number(res.headers.get("content-length") ?? 0) > MAX_SOURCE_BYTES) throw new Error("card image too large");
    const bytes = new Uint8Array(await res.arrayBuffer());
    if (bytes.byteLength > MAX_SOURCE_BYTES) throw new Error("card image too large");
    const mime = (res.headers.get("content-type") ?? "image/png").split(";")[0].trim();
    return { bytes, mime };
  },
  editImage: (args) => editImage({ apiKey, model, ...args }),
  async upload(bucket, path, bytes, opts) {
    const { error } = await admin.storage.from(bucket).upload(path, bytes, {
      contentType: opts.contentType, cacheControl: opts.cacheControl, upsert: true,
    });
    if (error) throw error;
  },
  publicUrl: (bucket, path) => admin.storage.from(bucket).getPublicUrl(path).data.publicUrl,
  async removeOldResults(userId, keepJobId) {
    const bucket = admin.storage.from("player-portraits-private");
    const { data } = await bucket.list(userId);
    const old = (data ?? []).map((f) => f.name).filter((n) => n !== `${keepJobId}.png`);
    if (old.length) await bucket.remove(old.map((n) => `${userId}/${n}`));
  },
  background: (work) => EdgeRuntime.waitUntil(work),
}));
