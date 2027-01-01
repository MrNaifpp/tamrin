// Builds the APNs provider JWT (ES256) and sends an alert push over HTTP/2.

function b64url(bytes: Uint8Array): string {
  const s = btoa(String.fromCharCode(...bytes));
  return s.replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function pemToPkcs8(pem: string): Uint8Array {
  const body = pem
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/\s+/g, "");
  const bin = atob(body);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

export async function makeApnsJwt(opts: {
  keyId: string;
  teamId: string;
  authKeyPem: string;
  nowSeconds: number;
}): Promise<string> {
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToPkcs8(opts.authKeyPem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const header = b64url(new TextEncoder().encode(
    JSON.stringify({ alg: "ES256", kid: opts.keyId }),
  ));
  const payload = b64url(new TextEncoder().encode(
    JSON.stringify({ iss: opts.teamId, iat: opts.nowSeconds }),
  ));
  const signingInput = `${header}.${payload}`;
  const sig = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signingInput),
  );
  return `${signingInput}.${b64url(new Uint8Array(sig))}`;
}

// Apple wants one provider token reused for 20 to 60 minutes, and answers 429
// TooManyProviderTokenUpdates when it changes more often. Every outbox row is
// its own send-push call, so a token minted per call meant one new token per
// recipient of a group push. Instead every call shares the token stored in the
// database and a new one is made once it is this old.
export const PROVIDER_TOKEN_MAX_AGE_SECONDS = 50 * 60;

export async function sharedProviderToken(opts: {
  nowSeconds: number;
  mint: (nowSeconds: number) => Promise<string>;
  read: () => Promise<{ token: string; issuedAt: number } | null>;
  // Stores the token unless a fresh one is already there, and answers with
  // whichever token is stored. A burst that finds the old token expired then
  // still ends up on one token. null when the store cannot be used.
  claim: (token: string, issuedAt: number) => Promise<string | null>;
}): Promise<string> {
  const stored = await opts.read();
  if (stored && opts.nowSeconds - stored.issuedAt < PROVIDER_TOKEN_MAX_AGE_SECONDS) {
    return stored.token;
  }
  const minted = await opts.mint(opts.nowSeconds);
  return (await opts.claim(minted, opts.nowSeconds)) ?? minted;
}

// What rides beside `aps`. A tap opens `event_id`. `workspace_id` goes only
// with the pushes about joining a group, which are not about an exercise: a
// group with no exercise sends no event, and the open app (PushAppDelegate)
// needs something to tell that push from a notification it has no reason to
// refresh for. Every other push keeps the payload it always had.
export function apnsData(
  row: { event_id?: string | null; workspace_id?: string | null },
): Record<string, unknown> {
  return row.workspace_id
    ? { event_id: row.event_id, workspace_id: row.workspace_id }
    : { event_id: row.event_id };
}

// Whoever a push is about, for the app to show his picture on it.
export type PushPerson = { id: string; name: string; picture: string | null };

// Nobody, unless the words are already his (deedOf in copy.ts). iOS writes his
// name where the title goes, so on any other push it would cover the title.
export function pushPerson(
  copy: { title: string },
  actorId: string | null | undefined,
  actor: { name?: string | null; avatar_url?: string | null } | null,
): PushPerson | null {
  const name = actor?.name?.trim();
  return actorId && name && copy.title === name
    ? { id: actorId, name, picture: actor?.avatar_url || null }
    : null;
}

// What goes to the phone. `mutable-content` wakes the app's notification
// service (TamrinNotificationService), which reads `person` and puts his
// picture on the push. An app from before it ignores both and shows the same
// words under its own icon.
export function apnsPayload(push: {
  title: string;
  body: string;
  data: Record<string, unknown>;
  person?: PushPerson | null;
}): Record<string, unknown> {
  const aps = { alert: { title: push.title, body: push.body }, sound: "default" };
  return push.person
    ? { aps: { ...aps, "mutable-content": 1 }, ...push.data, person: push.person }
    : { aps, ...push.data };
}

export async function sendApns(opts: {
  host: string; // https://api.sandbox.push.apple.com
  deviceToken: string;
  topic: string; // bundle id
  jwt: string;
  title: string;
  body: string;
  data: Record<string, unknown>;
  person?: PushPerson | null;
}): Promise<{ ok: boolean; status: number; text: string }> {
  const res = await fetch(`${opts.host}/3/device/${opts.deviceToken}`, {
    method: "POST",
    headers: {
      "authorization": `bearer ${opts.jwt}`,
      "apns-topic": opts.topic,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    },
    body: JSON.stringify(apnsPayload(opts)),
  });
  const text = await res.text();
  return { ok: res.ok, status: res.status, text };
}
