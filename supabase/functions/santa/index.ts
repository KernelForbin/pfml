// @ts-nocheck
// (the core below is plain JavaScript, so a browser can run the same code)
//
// santa: Secret Santa (README, Secret Santa). Each player is secretly given
// another, in one loop through everyone, to pick a song for. Deployed by
// hand from the Supabase dashboard (Edge Functions, name "santa"). Its
// secrets, never in the site or the repo:
//   SANTA_KEY       32 random bytes, base64. Seals each giftee (AES-GCM);
//                   it exists only here, so the database holds nothing but
//                   scrambled boxes, and nobody reads a pair there.
//   RESEND_API_KEY  email, through Resend (mail.pfml.fun)
//   EMAIL_FROM      the sender, e.g. PFML <hello@mail.pfml.fun>
//
// POST {"action": ...} as a signed-in member:
//   "draw"     the admin. {draw, label, players: [player ids], dry}. Draws,
//              seals each giftee, saves the boxes (santa_save, which tells
//              everyone in it in their inbox and by push, or for a dry run
//              only the admin), and emails the same people. Answers how
//              many, never who: {players, emailed, asked}.
//   "mine"     any member: their own giftee in each draw they can see.
//   "reveal"   any member: who had whom in a draw the admin has revealed.
//   "takeout"  the admin. {draw, player}: whoever had them takes their
//              giftee, sealed afresh, and is told it changed.
//   "email"    the admin. {draw, players}: the draw's email again, to those
//              players only, for ones that didn't arrive. {emailed, asked,
//              picked}.
// It never logs a pair, never puts a name in an email or a push, and never
// answers with anyone's giftee but the caller's own until a draw is
// revealed.

const ALLOWED_ORIGINS = ["https://pfml.fun", "http://localhost:8000", "http://127.0.0.1:8000"];
const SITE = "https://pfml.fun/";

function cors(origin: string | null): Record<string, string> {
  return {
    "Access-Control-Allow-Origin": origin && ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0],
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

function reply(body: unknown, status: number, origin: string | null): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors(origin), "Content-Type": "application/json" },
  });
}

// Supabase's own keys: the new JSON dictionaries first, the legacy names after.
function projectKey(kind: "publishable" | "secret"): string {
  const dict = Deno.env.get(kind === "publishable" ? "SUPABASE_PUBLISHABLE_KEYS" : "SUPABASE_SECRET_KEYS");
  if (dict) {
    try {
      const keys = JSON.parse(dict);
      if (keys.default) return keys.default;
    } catch { /* fall through to the legacy name */ }
  }
  return Deno.env.get(kind === "publishable" ? "SUPABASE_ANON_KEY" : "SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";

// A refusal the database gave, worth showing the admin as it is.
class Refused extends Error {}

// Who's calling: their account id, from their own sign-in, or null.
async function callerId(authorization: string | null): Promise<string | null> {
  if (!authorization || !authorization.startsWith("Bearer ")) return null;
  const res = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { apikey: projectKey("publishable"), Authorization: authorization },
  });
  if (!res.ok) return null;
  const user = await res.json();
  return typeof user?.id === "string" ? user.id : null;
}

// A database function, as the caller (their own sign-in decides what it says).
async function asCaller(name: string, authorization: string, body: unknown = {}): Promise<any> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: projectKey("publishable"), Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  if (!res.ok) throw new Error(`${name}: ${res.status}`);
  return res.json();
}

// A database function, with the secret key. A refusal (an exception the
// function raises) comes back as Refused, with its message.
async function rpc(name: string, body: unknown): Promise<any> {
  const key = projectKey("secret");
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  if (!res.ok) {
    let err: any = null;
    try { err = JSON.parse(await res.text()); } catch { /* not JSON */ }
    if (err && err.code === "P0001" && typeof err.message === "string") throw new Refused(err.message);
    throw new Error(`${name}: ${res.status}`);
  }
  return res.json();
}

// ---- core: plain JavaScript, so a browser can run this same code (README, Secret Santa) ----

function b64(bytes) {
  let s = "";
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return btoa(s);
}

function unb64(text) {
  const s = atob(text);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}

// A whole number from 0 to n - 1, each as likely as the next: a random
// number from the top of the range would favour the low ones, so it's
// thrown back.
function randomBelow(n) {
  const limit = Math.floor(0x100000000 / n) * n;
  const buf = new Uint32Array(1);
  for (;;) {
    crypto.getRandomValues(buf);
    if (buf[0] < limit) return buf[0] % n;
  }
}

// One loop through everyone, in an order nobody sees: each gives to the
// next, so nobody draws themselves and no two just swap.
function drawLoop(ids) {
  const order = ids.slice();
  for (let i = order.length - 1; i > 0; i--) {
    const j = randomBelow(i + 1);
    const t = order[i]; order[i] = order[j]; order[j] = t;
  }
  return order.map(function (giver, i) { return { giver: giver, giftee: order[(i + 1) % order.length] }; });
}

async function sealingKey(secret) {
  const raw = unb64(secret || "");
  if (raw.length !== 32) throw new Error("SANTA_KEY must be 32 bytes, in base64");
  return crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
}

// A giftee's player id, sealed to its draw and its giver: a box copied to
// another row, or another draw, won't open.
async function seal(key, draw, giver, giftee) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const bound = new TextEncoder().encode(draw + "|" + giver);
  const sealed = new Uint8Array(await crypto.subtle.encrypt(
    { name: "AES-GCM", iv: iv, additionalData: bound }, key, new TextEncoder().encode(giftee)));
  const out = new Uint8Array(12 + sealed.length);
  out.set(iv);
  out.set(sealed, 12);
  return b64(out);
}

async function unseal(key, draw, giver, box) {
  const raw = unb64(box);
  const bound = new TextEncoder().encode(draw + "|" + giver);
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: raw.slice(0, 12), additionalData: bound }, key, raw.slice(12));
  return new TextDecoder().decode(plain);
}

// ---- end core ----

// The email: that it's ready, and where to look. Never the name: Resend
// keeps a copy of every email it sends, which its account holder can read.
function email(from: string, to: string, label: string, dry: boolean, changed: boolean) {
  const what = changed ? `There's been a change to the Secret Santa drawing for ${label}.` : `Names have been drawn for ${label}.`;
  const dryNote = dry ? "\n\nThis is a dry run: nobody else was told." : "";
  return {
    from,
    to: [to],
    subject: changed ? `Secret Santa Drawing for PFML ${label}, changed` : `Secret Santa Drawing for PFML ${label}`,
    text: `${what} Sign in to PFML to see who you're picking a song for, and keep it to yourself.\n\n` +
      `When you submit your track, in visible, pre-voting comments, simply say "A gift for ____." ` +
      `No more context needed.\n\n${SITE}${dryNote}`,
  };
}

// Sends one email to each address, in as few requests as Resend takes
// (its batch call, up to 100 a request), not one request each: one at a
// time, Round 13's draw went past Resend's 10 requests a second and 9 of
// 19 were refused with 429 (2026-11-30). A 429 waits as long as Resend
// says (retry-after, at most 5 seconds) and tries twice more; a batch is
// one request, so it's all sent or none. Answers how many went.
async function sendEmails(to: string[], label: string, dry: boolean, changed: boolean): Promise<number> {
  const key = Deno.env.get("RESEND_API_KEY"), from = Deno.env.get("EMAIL_FROM");
  if (!key || !from) return 0;
  let sent = 0;
  for (let i = 0; i < to.length; i += 100) {
    const batch = to.slice(i, i + 100).map((t) => email(from, t, label, dry, changed));
    for (let tries = 1; ; tries++) {
      const res = await fetch("https://api.resend.com/emails/batch", {
        method: "POST",
        headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
        body: JSON.stringify(batch),
      });
      if (res.ok) { sent += batch.length; break; }
      console.error(`email: ${res.status}`);
      if (res.status !== 429 || tries >= 3) break;
      const wait = Math.min(5, Math.max(1, Number(res.headers.get("retry-after")) || 1));
      await new Promise((r) => setTimeout(r, wait * 1000));
    }
  }
  return sent;
}

function isIds(list: unknown): list is string[] {
  return Array.isArray(list) && list.every((x) => typeof x === "string" && /^[A-Za-z0-9_-]{1,64}$/.test(x));
}

async function draw(body: any, me: string, key: CryptoKey) {
  const id = String(body?.draw ?? ""), label = String(body?.label ?? "").trim(), dry = body?.dry === true;
  const players = body?.players;
  if (!/^[a-z0-9-]{1,40}$/.test(id)) throw new Refused("The draw needs a short name, like season3-r13.");
  if (label.length < 1 || label.length > 80) throw new Refused("The draw needs a label, like Round 13.");
  if (!isIds(players) || new Set(players).size !== players.length || players.length < 3 || players.length > 100) {
    throw new Refused("A draw is 3 to 100 different players.");
  }
  const members: { competitor_id: string; user_id: string }[] = await rpc("santa_members", { p_players: players });
  const account = new Map(members.map((m) => [m.competitor_id, m.user_id]));
  const missing = players.filter((p) => !account.has(p)).length;
  if (missing) throw new Refused(`${missing} of them ${missing === 1 ? "hasn't" : "haven't"} signed in to PFML yet, so they couldn't be told.`);
  const pairs = [];
  for (const p of drawLoop(players)) {
    const giver = account.get(p.giver)!;
    pairs.push({ giver, box: await seal(key, id, giver, p.giftee) });
  }
  const n = await rpc("santa_save", { p_draw: id, p_label: label, p_dry: dry, p_by: me, p_pairs: pairs });
  const emails: { email: string }[] = await rpc("santa_emails", { p_draw: id });
  const emailed = await sendEmails(emails.map((e) => e.email), label, dry, false);
  return { players: n, emailed, asked: emails.length };
}

// The admin, after a draw whose emails didn't all go: the same email again,
// to the players the admin picks and nobody else (the user's call: they pick
// who missed theirs, so nobody gets two), if they give in that draw, it
// isn't revealed, and for a dry run only the admin's own. Answers how many.
async function emailAgain(body: any) {
  const id = String(body?.draw ?? ""), players = body?.players;
  if (!isIds(players) || players.length < 1 || players.length > 100 || new Set(players).size !== players.length) {
    throw new Refused("Pick 1 to 100 players to email.");
  }
  const rows: { email: string; label: string; dry_run: boolean }[] =
    await rpc("santa_emails_for", { p_draw: id, p_players: players });
  if (!rows.length) throw new Refused("None of them can be emailed for that draw: they aren't in it, or it's been revealed.");
  const emailed = await sendEmails(rows.map((r) => r.email), rows[0].label, rows[0].dry_run, false);
  return { emailed, asked: rows.length, picked: players.length };
}

async function mine(me: string, key: CryptoKey) {
  const rows: { draw_id: string; label: string; dry_run: boolean; revealed_at: string | null; box: string }[] =
    await rpc("santa_box", { p_user: me });
  const draws = [];
  for (const r of rows) {
    let giftee: string | null = null;
    try { giftee = await unseal(key, r.draw_id, me, r.box); } catch { console.error("a box wouldn't open"); }
    draws.push({ draw: r.draw_id, label: r.label, dry_run: r.dry_run, revealed_at: r.revealed_at, giftee });
  }
  return { draws };
}

// Every pair in a draw, in the loop's order.
async function openAll(id: string, key: CryptoKey) {
  const boxes: { giver: string; competitor_id: string; box: string }[] = await rpc("santa_boxes", { p_draw: id });
  const next = new Map<string, string>();
  for (const b of boxes) next.set(b.competitor_id, await unseal(key, id, b.giver, b.box));
  return { boxes, next };
}

async function reveal(body: any, authorization: string, key: CryptoKey) {
  const id = String(body?.draw ?? "");
  // only a draw this member may see, and only once it's revealed
  const status: { draw_id: string; revealed_at: string | null }[] = await asCaller("santa_status", authorization);
  if (!status.some((s) => s.draw_id === id && s.revealed_at)) throw new Refused("That draw hasn't been revealed.");
  const { boxes, next } = await openAll(id, key);
  const pairs = [];
  let at = boxes.length ? boxes[0].competitor_id : "";
  for (let i = 0; i < boxes.length; i++) {
    pairs.push({ giver: at, giftee: next.get(at) ?? "" });
    at = next.get(at) ?? "";
  }
  return { draw: id, pairs };
}

async function takeOut(body: any, me: string, key: CryptoKey) {
  const id = String(body?.draw ?? ""), gone = String(body?.player ?? "");
  const { boxes, next } = await openAll(id, key);
  if (boxes.length <= 3) throw new Refused("A draw can't go below 3 players.");
  const goneRow = boxes.find((b) => b.competitor_id === gone);
  if (!goneRow) throw new Refused("They aren't in that draw.");
  const theirs = next.get(gone)!;
  const before = boxes.find((b) => next.get(b.competitor_id) === gone);
  if (!before) throw new Refused("Nobody was giving to them.");
  const box = await seal(key, id, before.giver, theirs);
  const told: { email: string | null; label: string; dry_run: boolean }[] = await rpc("santa_take_out",
    { p_draw: id, p_by: me, p_gone: goneRow.giver, p_giver: before.giver, p_box: box });
  const t = told[0];
  const emailed = t && t.email ? (await sendEmails([t.email], t.label, t.dry_run, true)) === 1 : false;
  return { players: boxes.length - 1, emailed };
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin");
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(origin) });
  if (req.method !== "POST") return reply({ error: "POST only" }, 405, origin);
  const authorization = req.headers.get("Authorization");
  const me = await callerId(authorization);
  if (!me || !(await asCaller("is_member", authorization!).catch(() => false))) {
    return reply({ error: "members only" }, 401, origin);
  }

  let body: any;
  try { body = await req.json(); } catch { return reply({ error: "bad request" }, 400, origin); }
  const action = String(body?.action ?? "");

  try {
    const key = await sealingKey(Deno.env.get("SANTA_KEY"));
    if (action === "mine") return reply(await mine(me, key), 200, origin);
    if (action === "reveal") return reply(await reveal(body, authorization!, key), 200, origin);
    if (action === "draw" || action === "takeout" || action === "email") {
      if ((await asCaller("is_admin", authorization!)) !== true) return reply({ error: "the admin only" }, 403, origin);
      if (action === "email") return reply(await emailAgain(body), 200, origin);
      return reply(action === "draw" ? await draw(body, me, key) : await takeOut(body, me, key), 200, origin);
    }
    return reply({ error: "unknown action" }, 400, origin);
  } catch (e) {
    if (e instanceof Refused) return reply({ error: e.message }, 400, origin);
    // never the boxes or the pairs: only what went wrong
    console.error(String(e instanceof Error ? e.message : e));
    return reply({ error: "Secret Santa failed" }, 502, origin);
  }
});
