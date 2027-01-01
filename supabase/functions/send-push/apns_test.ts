import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { apnsData, apnsPayload, PROVIDER_TOKEN_MAX_AGE_SECONDS, pushPerson, sharedProviderToken } from "./apns.ts";
import { copyFor } from "./copy.ts";

const NOW = 1_800_000_000;

// A store holding one token, recording what the code asked of it.
function fixture(stored: { token: string; issuedAt: number } | null, claimAnswer?: string | null) {
  const calls = { minted: [] as number[], claimed: [] as [string, number][] };
  const opts = {
    nowSeconds: NOW,
    mint: (now: number) => {
      calls.minted.push(now);
      return Promise.resolve(`minted@${now}`);
    },
    read: () => Promise.resolve(stored),
    claim: (token: string, issuedAt: number) => {
      calls.claimed.push([token, issuedAt]);
      return Promise.resolve(claimAnswer === undefined ? token : claimAnswer);
    },
  };
  return { opts, calls };
}

Deno.test("reuses a stored token younger than the max age", async () => {
  const { opts, calls } = fixture({ token: "stored", issuedAt: NOW - PROVIDER_TOKEN_MAX_AGE_SECONDS + 1 });
  assertEquals(await sharedProviderToken(opts), "stored");
  assertEquals(calls.minted, []);
  assertEquals(calls.claimed, []);
});

Deno.test("max age sits inside Apple's 20 to 60 minute window", () => {
  assertEquals(PROVIDER_TOKEN_MAX_AGE_SECONDS > 20 * 60, true);
  assertEquals(PROVIDER_TOKEN_MAX_AGE_SECONDS < 60 * 60, true);
});

Deno.test("makes and claims a new token once the stored one reaches the max age", async () => {
  const { opts, calls } = fixture({ token: "stored", issuedAt: NOW - PROVIDER_TOKEN_MAX_AGE_SECONDS });
  assertEquals(await sharedProviderToken(opts), `minted@${NOW}`);
  assertEquals(calls.minted, [NOW]);
  assertEquals(calls.claimed, [[`minted@${NOW}`, NOW]]);
});

Deno.test("makes and claims a new token when none is stored", async () => {
  const { opts, calls } = fixture(null);
  assertEquals(await sharedProviderToken(opts), `minted@${NOW}`);
  assertEquals(calls.claimed, [[`minted@${NOW}`, NOW]]);
});

Deno.test("uses the token another call claimed first", async () => {
  const { opts } = fixture(null, "theirs");
  assertEquals(await sharedProviderToken(opts), "theirs");
});

Deno.test("falls back to its own token when the store cannot be used", async () => {
  const { opts } = fixture(null, null);
  assertEquals(await sharedProviderToken(opts), `minted@${NOW}`);
});

Deno.test("a push about an exercise carries only the event to open", () => {
  assertEquals(apnsData({ event_id: "e-1" }), { event_id: "e-1" });
  // The row as it reads once push_outbox has the column, on any other kind.
  assertEquals(apnsData({ event_id: "e-1", workspace_id: null }), { event_id: "e-1" });
});

Deno.test("a push about joining a group names the group, with or without an event", () => {
  assertEquals(
    apnsData({ event_id: "e-1", workspace_id: "w-1" }),
    { event_id: "e-1", workspace_id: "w-1" },
  );
  // No upcoming exercise: the tap only opens the app, the group still rides.
  assertEquals(
    apnsData({ event_id: null, workspace_id: "w-1" }),
    { event_id: null, workspace_id: "w-1" },
  );
});

// The notification service reads `person` (PersonNotification.swift), and runs
// at all only because of `mutable-content`.
Deno.test("a push somebody is behind carries him and wakes the service", () => {
  const actor = { name: " فهد ", avatar_url: "https://x.test/fahad.jpg?v=3" };
  const copy = copyFor("member_registered", "تمرين الخميس", { actorName: actor.name })!;
  assertEquals(apnsPayload({ ...copy, data: { event_id: "e-1" }, person: pushPerson(copy, "u-1", actor) }), {
    aps: {
      alert: { title: "فهد", body: "سجّل في تمرين الخميس ⚽" },
      sound: "default",
      "mutable-content": 1,
    },
    event_id: "e-1",
    person: { id: "u-1", name: "فهد", picture: "https://x.test/fahad.jpg?v=3" },
  });
});

Deno.test("the app's own push keeps the payload it always had", () => {
  const copy = copyFor("event_full", "تمرين الخميس")!;
  const wanted = {
    aps: { alert: { title: "اكتمل العدد 🎉", body: "امتلأت مقاعد تمرين الخميس" }, sound: "default" },
    event_id: "e-1",
  };
  assertEquals(apnsPayload({ ...copy, data: { event_id: "e-1" } }), wanted);
  // Even if its row names somebody: iOS would put his name over that title.
  assertEquals(
    apnsPayload({ ...copy, data: { event_id: "e-1" }, person: pushPerson(copy, "u-1", { name: "فهد", avatar_url: null }) }),
    wanted,
  );
});

Deno.test("nobody is sent who cannot be named, and a missing picture is no reason not to send him", () => {
  const copy = { title: "فهد" };
  assertEquals(pushPerson(copy, "u-1", { name: "فهد", avatar_url: null }), { id: "u-1", name: "فهد", picture: null });
  assertEquals(pushPerson(copy, "u-1", { name: "فهد", avatar_url: "" }), { id: "u-1", name: "فهد", picture: null });
  assertEquals(pushPerson(copy, null, { name: "فهد" }), null);
  assertEquals(pushPerson(copy, "u-1", null), null);
  assertEquals(pushPerson(copy, "u-1", { name: "  " }), null);
  assertEquals(pushPerson(copy, "u-1", { name: "خالد" }), null);
});
