// Real cases: what fixed (or did not fix) a phone, sent by shops from the app and published to
// every app (`GET /cases`). Schema: ../schema.sql.
//
// WHY a separate module with no import: it is tested by `node --test` against a real SQLite
// (test/cases.test.ts), without the Workers runtime. Erasable TypeScript only (no enum), so
// Node runs it as is.
//
// Trust rule: a case from a licensed shop is published at once and counted under that shop
// (one key = one shop, however many Macs). Any other case is stored and waits for review
// (`accepted = 0`), so a stranger cannot flood the counts every app shows.

export interface CasesEnv {
  CASES_DB?: D1Database;
}

/**
 * The normalised key when the licence is active ON THIS DEVICE, else null (the worker reads its
 * LICENSES KV). WHY the device: a key copied to another Mac must not publish under the shop.
 */
export type LicenceCheck = (licenseKey: string, deviceId: string) => Promise<string | null>;

export interface CaseInput {
  id: string;
  model: string;
  signalKind: string;
  signalValue: string;
  part: string | null;
  action: string;
  partKind: string;
  outcome: string;
  month: string;
  deviceId: string;
  licenseKey: string | null;
}

const ACTIONS = new Set(["reseat", "replace", "remove", "clean", "restore", "board", "device_swap", "other"]);
const PART_KINDS = new Set(["genuine", "compatible", "donor", "none", "unknown"]);
const OUTCOMES = new Set(["fixed", "not_fixed"]);
const SIGNAL_VALUE: Record<string, RegExp> = {
  smc_word: /^0x[0-9a-f]{1,10}$/i,
  smc_key: /^[A-Za-z0-9]{4}$/,
  missing_sensor: /^[A-Za-z0-9]{2,8}$/,
};
const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const MODEL = /^iPhone\d{1,2},\d{1,2}$/;
const PART = /^[a-z][a-z_]{1,39}$/;
const MONTH = /^20\d{2}-(0[1-9]|1[0-2])$/;

/** Cases one shop may send in 24 h: a busy shop records a few a day. */
export const DAILY_LIMIT = 50;

const HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Content-Type": "application/json",
};

function reply(data: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), { status, headers: { ...HEADERS, ...extra } });
}

function text(value: unknown): string | null {
  return typeof value === "string" ? value.trim() : null;
}

/** Every field checked against what the app can send; anything else is refused whole. */
export function validateCase(body: unknown): { ok: true; value: CaseInput } | { ok: false; error: string } {
  if (typeof body !== "object" || body === null) return { ok: false, error: "body must be an object" };
  const b = body as Record<string, unknown>;
  const signal = (typeof b.signal === "object" && b.signal !== null ? b.signal : {}) as Record<string, unknown>;

  const id = text(b.id)?.toLowerCase() ?? "";
  const model = text(b.model) ?? "";
  const signalKind = text(signal.kind) ?? "";
  // SMC words in lower case, as the app's table writes them (0x200000), so they group together.
  const rawValue = text(signal.value) ?? "";
  const signalValue = signalKind === "smc_word" ? rawValue.toLowerCase() : rawValue;
  const part = b.part === undefined || b.part === null ? null : text(b.part);
  const action = text(b.action) ?? "";
  const partKind = text(b.part_kind) ?? "";
  const outcome = text(b.outcome) ?? "";
  const month = text(b.date) ?? "";
  const deviceId = text(b.deviceId) ?? "";
  const licenseKey = text(b.licenseKey);

  if (!ID.test(id)) return { ok: false, error: "id" };
  if (!MODEL.test(model)) return { ok: false, error: "model" };
  const valuePattern = SIGNAL_VALUE[signalKind];
  if (!valuePattern || !valuePattern.test(signalValue)) return { ok: false, error: "signal" };
  if (part !== null && !PART.test(part)) return { ok: false, error: "part" };
  if (!ACTIONS.has(action)) return { ok: false, error: "action" };
  if (!PART_KINDS.has(partKind)) return { ok: false, error: "part_kind" };
  if (!OUTCOMES.has(outcome)) return { ok: false, error: "outcome" };
  if (!MONTH.test(month)) return { ok: false, error: "date" };
  if (deviceId.length < 8 || deviceId.length > 128) return { ok: false, error: "deviceId" };

  return {
    ok: true,
    value: { id, model, signalKind, signalValue, part, action, partKind, outcome, month, deviceId, licenseKey: licenseKey || null },
  };
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/**
 * `POST /cases`. 200 `{stored, published}` when the case is kept (or was already: a resend is a
 * no-op), 400 on a field the app cannot send, 429 past the daily limit, 503 without a database.
 */
export async function handlePostCase(request: Request, env: CasesEnv, checkLicence: LicenceCheck, now = new Date()): Promise<Response> {
  if (!env.CASES_DB) return reply({ error: "cases are not configured" }, 503);
  let body: unknown;
  try { body = await request.json(); } catch { return reply({ error: "invalid JSON" }, 400); }
  const checked = validateCase(body);
  if (!checked.ok) return reply({ error: `invalid ${checked.error}` }, 400);
  const c = checked.value;

  // WHY the normalised key from the licence check, not the raw one: « abcd-… » and « ABCD… »
  // are the same shop.
  const licensedKey = c.licenseKey ? await checkLicence(c.licenseKey, c.deviceId) : null;
  const shop = await sha256(licensedKey ? `license:${licensedKey}` : `device:${c.deviceId}`);

  const since = new Date(now.getTime() - 24 * 3600 * 1000).toISOString();
  const recent = await env.CASES_DB
    .prepare("SELECT COUNT(*) AS n FROM cases WHERE shop = ? AND received_at > ?")
    .bind(shop, since)
    .first<{ n: number }>();
  if ((recent?.n ?? 0) >= DAILY_LIMIT) return reply({ error: "too many cases today" }, 429);

  // INSERT OR IGNORE: the id is the app's; a resend (or another shop reusing an id) never
  // overwrites what is stored.
  await env.CASES_DB
    .prepare(
      `INSERT OR IGNORE INTO cases
       (id, shop, model, signal_kind, signal_value, part, action, part_kind, outcome, month, accepted, received_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(c.id, shop, c.model, c.signalKind, c.signalValue, c.part, c.action, c.partKind, c.outcome, c.month,
          licensedKey ? 1 : 0, now.toISOString())
    .run();

  return reply({ stored: true, published: licensedKey !== null });
}

interface CaseRow {
  id: string;
  model: string;
  signal_kind: string;
  signal_value: string;
  part: string | null;
  action: string;
  part_kind: string;
  outcome: string;
  month: string;
}

/**
 * `GET /cases`: every published case, in the app's `RealCase` shape (origin `atelier`, no shop,
 * no source). Cached an hour at the edge: the app reads it once per launch.
 */
export async function handleGetCases(env: CasesEnv): Promise<Response> {
  if (!env.CASES_DB) return reply({ cases: [] }, 200);
  const { results } = await env.CASES_DB
    .prepare(
      `SELECT id, model, signal_kind, signal_value, part, action, part_kind, outcome, month
       FROM cases WHERE accepted = 1 ORDER BY month DESC, id`,
    )
    .all<CaseRow>();
  const cases = (results ?? []).map((r) => ({
    id: r.id,
    model: r.model,
    signal: { kind: r.signal_kind, value: r.signal_value, slot: null },
    part: r.part,
    action: r.action,
    part_kind: r.part_kind,
    outcome: r.outcome,
    origin: "atelier",
    source: null,
    date: r.month,
  }));
  return reply({ cases }, 200, { "Cache-Control": "public, max-age=3600" });
}
