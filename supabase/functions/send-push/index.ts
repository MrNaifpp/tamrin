import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { copyFor } from "./copy.ts";
import {
  apnsData,
  makeApnsJwt,
  PROVIDER_TOKEN_MAX_AGE_SECONDS,
  pushPerson,
  sendApns,
  sharedProviderToken,
} from "./apns.ts";
import { makeWebPushServer, sendWebPush, type WebResult, webPushPayload } from "./webpush.ts";

const SEND_PUSH_SECRET = Deno.env.get("SEND_PUSH_SECRET")!;
const APNS_TOPIC = Deno.env.get("APNS_BUNDLE_ID")!;

// A device token is only valid on the APNs environment that issued it: Xcode
// builds register against sandbox, TestFlight and App Store builds against
// production. device_tokens doesn't record which one a row came from, so we
// try the configured host first and fall back to its sibling when Apple
// answers BadDeviceToken.
const APNS_SANDBOX = "https://api.sandbox.push.apple.com";
const APNS_PRODUCTION = "https://api.push.apple.com";
const APNS_HOST = Deno.env.get("APNS_HOST") ?? APNS_SANDBOX;
const APNS_FALLBACK_HOST = APNS_HOST === APNS_PRODUCTION ? APNS_SANDBOX : APNS_PRODUCTION;

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

Deno.serve(async (req) => {
  // 1. Auth — server-only.
  if (req.headers.get("authorization") !== `Bearer ${SEND_PUSH_SECRET}`) {
    return new Response("unauthorized", { status: 401 });
  }

  const { outbox_id } = await req.json().catch(() => ({}));
  if (!outbox_id) return new Response("missing outbox_id", { status: 400 });

  // 2. Load the outbox row (authoritative).
  const { data: row } = await admin
    .from("push_outbox")
    // The whole row, not named columns: this runs both before and after a
    // migration adds optional fields, and must work on either side of it.
    .select("*")
    .eq("id", outbox_id)
    .single();
  if (!row) return new Response("outbox row not found", { status: 404 });

  const fail = async (msg: string) => {
    await admin.from("push_outbox").update({
      status: "failed",
      last_error: msg.slice(0, 500),
      attempts: 1,
    }).eq("id", row.id);
    return new Response(msg, { status: 200 }); // 200: we recorded the failure
  };

  // 3. Recipients: the iPhones the person signed in on, and the browsers that
  // allowed notifications (the web app, mostly Android).
  const { data: tokens } = await admin
    .from("device_tokens")
    .select("apns_token")
    .eq("user_id", row.user_id);
  const { data: webSubs } = await admin
    .from("web_push_subscriptions")
    .select("endpoint, p256dh, auth")
    .eq("user_id", row.user_id);
  const apple = tokens ?? [];
  const web = webSubs ?? [];
  if (apple.length === 0 && web.length === 0) return await fail("no device tokens");

  // 4. Event name (for copy).
  let eventName = "";
  let eventEnded = false;
  if (row.event_id) {
    const { data: ev } = await admin
      .from("events").select("name, start_date, end_date").eq("id", row.event_id).single();
    eventName = ev?.name ?? "";
    const end = Date.parse(ev?.end_date ?? ev?.start_date ?? "");
    eventEnded = !Number.isNaN(end) && end < Date.now();
  }

  // 4b. Who is behind it, for the copy that names him and his picture on it.
  let actor: { name: string | null; avatar_url: string | null } | null = null;
  if (row.actor_id) {
    const { data } = await admin
      .from("users").select("name, avatar_url").eq("user_id", row.actor_id).single();
    actor = data;
  }

  // 4c. The group, for the pushes about joining it. Only those rows carry a
  // workspace_id, and before its migration the column is simply not there.
  let workspaceName: string | null = null;
  if (row.workspace_id) {
    const { data: workspace } = await admin
      .from("workspaces").select("name").eq("id", row.workspace_id).single();
    workspaceName = workspace?.name ?? null;
  }

  // 4d. The reserve player who took a withdrawn seat (member_declined).
  let subjectName: string | null = null;
  if (row.subject_id) {
    const { data: subject } = await admin
      .from("users").select("name").eq("user_id", row.subject_id).single();
    subjectName = subject?.name ?? null;
  }

  // 5. Copy.
  const copy = copyFor(row.type, eventName, {
    actorName: actor?.name ?? null,
    guestCount: row.guest_count ?? null,
    fillPct: row.fill_pct ?? null,
    workspaceName,
    subjectName,
    eventEnded,
    // The two pushes about a vote that waits for a nominee (20261231130000).
    award: row.details ?? null,
    // «اكتمل العدد» to a member who has a place in it (20261231140000).
    seated: row.details?.seated === true,
  });
  if (!copy) return await fail(`no copy for type ${row.type}`);

  // 6a. Apple: one shared token for every device (see sharedProviderToken).
  // 400 BadDeviceToken means the token belongs to the other environment, not
  // that it is dead — the same token still delivers on the sibling host.
  const isWrongEnvironment = (r: { status: number; text: string }) =>
    r.status === 400 && r.text.includes("BadDeviceToken");

  const deliverApple = async (jwt: string, deviceToken: string) => {
    const payload = {
      deviceToken,
      topic: APNS_TOPIC,
      jwt,
      title: copy.title,
      body: copy.body,
      data: apnsData(row),
      person: pushPerson(copy, row.actor_id, actor),
    };
    const first = await sendApns({ host: APNS_HOST, ...payload });
    if (first.ok || !isWrongEnvironment(first)) return first;

    const second = await sendApns({ host: APNS_FALLBACK_HOST, ...payload });
    if (second.ok) return second;
    // Both environments rejected it. Keep each answer so the outbox says why.
    return {
      ...second,
      text: `${APNS_HOST} -> ${first.text}; ${APNS_FALLBACK_HOST} -> ${second.text}`,
    };
  };

  const appleResults = apple.length === 0 ? [] : await (async () => {
    // A missing table or function (send-push deployed before the migration)
    // leaves data null, and the call signs its own token as it used to.
    const jwt = await sharedProviderToken({
      nowSeconds: Math.floor(Date.now() / 1000),
      mint: (nowSeconds) =>
        makeApnsJwt({
          keyId: Deno.env.get("APNS_KEY_ID")!,
          teamId: Deno.env.get("APNS_TEAM_ID")!,
          authKeyPem: Deno.env.get("APNS_AUTH_KEY")!,
          nowSeconds,
        }),
      read: async () => {
        const { data } = await admin
          .from("apns_provider_token").select("token, issued_at").eq("id", 1).maybeSingle();
        return data
          ? { token: data.token, issuedAt: Math.floor(Date.parse(data.issued_at) / 1000) }
          : null;
      },
      claim: async (token, issuedAt) => {
        const { data } = await admin.rpc("claim_apns_provider_token", {
          p_token: token,
          p_issued_at: new Date(issuedAt * 1000).toISOString(),
          p_max_age_seconds: PROVIDER_TOKEN_MAX_AGE_SECONDS,
        });
        return data ?? null;
      },
    });
    return await Promise.all(apple.map((t) => deliverApple(jwt, t.apns_token)));
  })();

  // 6b. Browsers. A subscription the push service calls gone is deleted, so
  // dead browsers do not pile up the way old device tokens have.
  const webResults: WebResult[] = web.length === 0 ? [] : await (async () => {
    let server;
    try {
      server = await makeWebPushServer({
        vapidKeysJson: Deno.env.get("VAPID_KEYS") ?? "",
        subject: Deno.env.get("VAPID_SUBJECT") ?? "",
      });
    } catch (error) {
      // Missing or malformed secrets: record it rather than crash, so Apple
      // deliveries in the same row still count.
      return web.map(() => ({ ok: false, status: 0, text: `web push setup: ${error}`, gone: false }));
    }
    const payload = webPushPayload(copy, row.event_id ?? null);
    return await Promise.all(web.map(async (s) => {
      const result = await sendWebPush(server, s, payload);
      if (result.gone) {
        await admin.from("web_push_subscriptions").delete().eq("endpoint", s.endpoint);
      }
      return result;
    }));
  })();

  const results = [...appleResults, ...webResults];

  const anyOk = results.some((r) => r.ok);
  await admin.from("push_outbox").update({
    status: anyOk ? "sent" : "failed",
    sent_at: anyOk ? new Date().toISOString() : null,
    last_error: anyOk
      ? null
      : results.map((r) => `${r.status}:${r.text}`).join("; ").slice(0, 500),
    attempts: 1,
  }).eq("id", row.id);

  return new Response(JSON.stringify({ ok: anyOk }), {
    status: 200,
    headers: { "content-type": "application/json" },
  });
});
