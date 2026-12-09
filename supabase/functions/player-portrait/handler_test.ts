import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type Deps, type Job, makeHandler, MAX_PHOTO_BYTES } from "./handler.ts";
import { AWARD_PROMPT, CARD_PROMPT } from "./prompts.ts";

type Upload = { bucket: string; path: string; contentType: string; cacheControl?: string };

function deps(over: Partial<Deps> = {}) {
  const pending: Promise<void>[] = [];
  const log = {
    begun: [] as string[],
    finished: [] as [string, string | null, string | null][],
    prompts: [] as string[],
    uploads: [] as Upload[],
    removed: [] as [string, string][],
  };
  const d: Deps = {
    sharedSecret: "secret-1",
    cardSourcePrefix: "https://x/",
    now: () => 1_700_000_000_000,
    getUserId: async (auth) => (auth === "Bearer good" ? "user-1" : null),
    beginCardJob: async (uid) => {
      log.begun.push(uid);
      return { status: "started", job_id: "job-1", attempts_left: 2 };
    },
    finishJob: async (id, path, error) => { log.finished.push([id, path, error]); },
    loadJob: async (id) => ({
      id, user_id: "user-1", kind: "award", event_id: "event-1", status: "running",
      source_url: "https://x/user-1/card.png?v=1",
    } as Job),
    fetchImage: async () => ({ bytes: new Uint8Array([9]), mime: "image/png" }),
    editImage: async ({ prompt }) => { log.prompts.push(prompt); return new Uint8Array([7]); },
    upload: async (bucket, path, _bytes, opts) => {
      log.uploads.push({ bucket, path, contentType: opts.contentType, cacheControl: opts.cacheControl });
    },
    publicUrl: (bucket, path) => `https://store/${bucket}/${path}`,
    removeOldResults: async (uid, keep) => { log.removed.push([uid, keep]); },
    background: (p) => { pending.push(p); },
    ...over,
  };
  return { d, log, settle: () => Promise.all(pending) };
}

const photo = (auth = "Bearer good", bytes = new Uint8Array([1, 2, 3]), type = "image/jpeg") =>
  new Request("http://x/player-portrait", {
    method: "POST", headers: { authorization: auth, "content-type": type }, body: bytes,
  });

const award = (auth = "Bearer secret-1", body: unknown = { job_id: "job-9" }) =>
  new Request("http://x/player-portrait", {
    method: "POST", headers: { authorization: auth, "content-type": "application/json" },
    body: JSON.stringify(body),
  });

Deno.test("rejects a missing or bad JWT", async () => {
  const { d, log } = deps();
  const res = await makeHandler(d)(photo("Bearer bad"));
  assertEquals(res.status, 401);
  assertEquals(log.begun, []);
});

Deno.test("rejects a photo over 4 MB without spending a try", async () => {
  const { d, log } = deps();
  const res = await makeHandler(d)(photo("Bearer good", new Uint8Array(MAX_PHOTO_BYTES + 1)));
  assertEquals(res.status, 413);
  assertEquals(log.begun, []);
});

Deno.test("rejects something that is not a photo without spending a try", async () => {
  const { d, log } = deps();
  const res = await makeHandler(d)(photo("Bearer good", new Uint8Array([1]), "text/plain"));
  assertEquals(res.status, 415);
  assertEquals(log.begun, []);
});

Deno.test("no tries left is a 409 and never calls OpenAI", async () => {
  const { d, log, settle } = deps({
    beginCardJob: async () => ({ status: "no_attempts", attempts_left: 0 }),
  });
  const res = await makeHandler(d)(photo());
  await settle();
  assertEquals(res.status, 409);
  assertEquals(await res.json(), { status: "no_attempts", attempts_left: 0 });
  assertEquals(log.prompts, []);
});

Deno.test("running job is returned, not restarted", async () => {
  const { d, log, settle } = deps({
    beginCardJob: async () => ({ status: "running", job_id: "job-0", attempts_left: 1 }),
  });
  const res = await makeHandler(d)(photo());
  await settle();
  assertEquals(res.status, 202);
  assertEquals(await res.json(), { status: "running", job_id: "job-0", attempts_left: 1 });
  assertEquals(log.prompts, []);
});

Deno.test("started job runs OpenAI with CARD_PROMPT and stores the result privately", async () => {
  const { d, log, settle } = deps();
  const res = await makeHandler(d)(photo());
  assertEquals(res.status, 202);
  assertEquals(await res.json(), { status: "started", job_id: "job-1", attempts_left: 2 });
  await settle();
  assertEquals(log.begun, ["user-1"]);
  assertEquals(log.prompts, [CARD_PROMPT]);
  assertEquals(log.uploads, [{
    bucket: "player-portraits-private", path: "user-1/job-1.png", contentType: "image/png",
    cacheControl: undefined,
  }]);
  assertEquals(log.removed, [["user-1", "job-1"]]);
  assertEquals(log.finished, [["job-1", "user-1/job-1.png", null]]);
});

Deno.test("OpenAI failure finishes the card job with an error", async () => {
  const { d, log, settle } = deps({
    editImage: async () => { throw new Error("safety system"); },
  });
  await makeHandler(d)(photo());
  await settle();
  assertEquals(log.uploads, []);
  assertEquals(log.finished, [["job-1", null, "safety system"]]);
});

Deno.test("a failed cleanup does not fail a finished card", async () => {
  const { d, log, settle } = deps({
    removeOldResults: async () => { throw new Error("storage down"); },
  });
  await makeHandler(d)(photo());
  await settle();
  assertEquals(log.finished, [["job-1", "user-1/job-1.png", null]]);
});

Deno.test("award needs the shared secret", async () => {
  const { d, log, settle } = deps();
  const res = await makeHandler(d)(award("Bearer good"));
  await settle();
  assertEquals(res.status, 401);
  assertEquals(log.prompts, []);
});

Deno.test("award with an empty configured secret is refused", async () => {
  const { d } = deps({ sharedSecret: "" });
  const res = await makeHandler(d)(award("Bearer "));
  assertEquals(res.status, 401);
});

Deno.test("award only runs a running award job", async () => {
  const { d, log, settle } = deps({
    loadJob: async (id) => ({
      id, user_id: "user-1", kind: "card", event_id: null, status: "running", source_url: null,
    }),
  });
  const res = await makeHandler(d)(award());
  await settle();
  assertEquals(res.status, 409);
  assertEquals(log.prompts, []);
});

Deno.test("award uploads publicly with a year of cache and a version stamp", async () => {
  const { d, log, settle } = deps();
  const res = await makeHandler(d)(award());
  assertEquals(res.status, 202);
  await settle();
  assertEquals(log.prompts, [AWARD_PROMPT]);
  assertEquals(log.uploads, [{
    bucket: "player-cards", path: "user-1/award-event-1.png", contentType: "image/png",
    cacheControl: "31536000",
  }]);
  assertEquals(log.finished, [["job-9", "https://store/player-cards/user-1/award-event-1.png?v=1700000000", null]]);
});

Deno.test("award retries OpenAI once, then fails the job", async () => {
  let calls = 0;
  const { d, log, settle } = deps({
    editImage: async () => { calls++; throw new Error("timeout"); },
  });
  await makeHandler(d)(award());
  await settle();
  assertEquals(calls, 2);
  assertEquals(log.finished, [["job-9", null, "timeout"]]);
});

Deno.test("award succeeds on the retry", async () => {
  let calls = 0;
  const { d, log, settle } = deps({
    editImage: async () => { if (++calls === 1) throw new Error("timeout"); return new Uint8Array([7]); },
  });
  await makeHandler(d)(award());
  await settle();
  assertEquals(log.finished.length, 1);
  assertEquals(log.finished[0][2], null);
});

Deno.test("award refuses a source that is not the winner's own card", async () => {
  let fetched = false;
  const { d, log, settle } = deps({
    loadJob: async (id) => ({
      id, user_id: "user-1", kind: "award", event_id: "event-1", status: "running",
      source_url: "https://evil.example/huge.png",
    }),
    fetchImage: async () => { fetched = true; return { bytes: new Uint8Array([9]), mime: "image/png" }; },
  });
  await makeHandler(d)(award());
  await settle();
  assertEquals(fetched, false);
  assertEquals(log.finished, [["job-9", null, "source is not the winner's card"]]);
});

Deno.test("award refuses another player's card", async () => {
  const { d, log, settle } = deps({
    loadJob: async (id) => ({
      id, user_id: "user-1", kind: "award", event_id: "event-1", status: "running",
      source_url: "https://x/user-2/card.png?v=1",
    }),
  });
  await makeHandler(d)(award());
  await settle();
  assertEquals(log.finished, [["job-9", null, "source is not the winner's card"]]);
});

Deno.test("award skips the retry when the first try used most of the time", async () => {
  let calls = 0;
  let clock = 0;
  const { d, log, settle } = deps({
    now: () => clock,
    editImage: async () => { calls++; clock += 120_000; throw new Error("timeout"); },
  });
  await makeHandler(d)(award());
  await settle();
  assertEquals(calls, 1);
  assertEquals(log.finished, [["job-9", null, "timeout"]]);
});
