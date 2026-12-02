// Real cases endpoint against a real SQLite (node:sqlite) loaded with ../schema.sql.
// Run: node --test test/        (Node ≥ 23 strips the types of src/cases.ts by itself)
//
// WHY a fake D1 over SQLite and not mocks: the INSERT OR IGNORE, the daily count and the
// published filter are SQL; a mock would only check that a string was passed.
import { test } from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
import { handleGetCases, handlePostCase, validateCase, DAILY_LIMIT } from "../src/cases.ts";

/** The subset of D1 the module uses, over a real SQLite. */
function fakeD1() {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  return {
    db,
    prepare(sql: string) {
      let args: unknown[] = [];
      const statement = {
        bind(...a: unknown[]) { args = a; return statement; },
        async run() { const r = db.prepare(sql).run(...(args as never[])); return { meta: { changes: r.changes } }; },
        async all() { return { results: db.prepare(sql).all(...(args as never[])) }; },
        async first() { return db.prepare(sql).get(...(args as never[])) ?? null; },
      };
      return statement;
    },
  };
}

const LICENCE = "ABCD-1234-EFGH-5678";
const MAC = "mac-of-the-shop-0001";
/** Active on MAC only, as the worker's LICENSES KV would say. */
const licences = async (key: string, deviceId: string) =>
  key.toUpperCase() === LICENCE && deviceId === MAC ? LICENCE : null;

function body(over: Record<string, unknown> = {}) {
  return {
    id: crypto.randomUUID(),
    model: "iPhone15,4",
    signal: { kind: "smc_word", value: "0x200000" },
    part: "wireless_coil",
    action: "reseat",
    part_kind: "none",
    outcome: "fixed",
    date: "2026-12",
    deviceId: MAC,
    licenseKey: LICENCE,
    ...over,
  };
}

function post(payload: unknown) {
  return new Request("https://worker.test/cases", { method: "POST", body: JSON.stringify(payload) });
}

test("a licensed shop's case is stored, published, and comes back in the app's shape", async () => {
  const d1 = fakeD1();
  const env = { CASES_DB: d1 as unknown as D1Database };
  const payload = body();
  const res = await handlePostCase(post(payload), env, licences);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { stored: true, published: true });

  const list = await (await handleGetCases(env)).json() as { cases: Record<string, unknown>[] };
  assert.equal(list.cases.length, 1);
  assert.deepEqual(list.cases[0], {
    id: payload.id, model: "iPhone15,4", signal: { kind: "smc_word", value: "0x200000", slot: null },
    part: "wireless_coil", action: "reseat", part_kind: "none", outcome: "fixed",
    origin: "atelier", source: null, date: "2026-12",
  });
  // Nothing that identifies the shop or the Mac is published.
  assert.ok(!JSON.stringify(list).includes(MAC) && !JSON.stringify(list).includes(LICENCE));
});

test("without a licence (or with a key from another Mac) the case waits for review", async () => {
  const d1 = fakeD1();
  const env = { CASES_DB: d1 as unknown as D1Database };
  const free = await handlePostCase(post(body({ licenseKey: undefined })), env, licences);
  assert.deepEqual(await free.json(), { stored: true, published: false });
  const copied = await handlePostCase(post(body({ deviceId: "another-mac-0002" })), env, licences);
  assert.deepEqual(await copied.json(), { stored: true, published: false });

  const list = await (await handleGetCases(env)).json() as { cases: unknown[] };
  assert.equal(list.cases.length, 0, "an unreviewed case must not be published");
  const held = d1.db.prepare("SELECT COUNT(*) AS n FROM cases WHERE accepted = 0").get() as { n: number };
  assert.equal(held.n, 2);
});

test("a resend is a no-op and never overwrites the stored case", async () => {
  const d1 = fakeD1();
  const env = { CASES_DB: d1 as unknown as D1Database };
  const payload = body();
  await handlePostCase(post(payload), env, licences);
  const again = await handlePostCase(post({ ...payload, outcome: "not_fixed" }), env, licences);
  assert.equal(again.status, 200);
  const rows = d1.db.prepare("SELECT outcome FROM cases").all() as { outcome: string }[];
  assert.deepEqual(rows.map((r) => r.outcome), ["fixed"]);
});

test("every field the app cannot send is refused, the case is not stored", async () => {
  const d1 = fakeD1();
  const env = { CASES_DB: d1 as unknown as D1Database };
  const bad: Record<string, unknown>[] = [
    { id: "not-a-uuid" },
    { model: "Galaxy S24" },
    { signal: { kind: "smc_word", value: "<script>" } },
    { signal: { kind: "free_text", value: "x" } },
    { part: "Robert's phone" },
    { action: "replace_and_pray" },
    { part_kind: "stolen" },
    { outcome: "maybe" },
    { date: "2026-13" },
    { deviceId: "short" },
  ];
  for (const over of bad) {
    const res = await handlePostCase(post(body(over)), env, licences);
    assert.equal(res.status, 400, `accepted ${JSON.stringify(over)}`);
  }
  const res = await handlePostCase(new Request("https://worker.test/cases", { method: "POST", body: "{" }), env, licences);
  assert.equal(res.status, 400);
  const n = d1.db.prepare("SELECT COUNT(*) AS n FROM cases").get() as { n: number };
  assert.equal(n.n, 0);
});

test("SMC words are stored in lower case so 0x2A0000 and 0x2a0000 count together", () => {
  const checked = validateCase(body({ signal: { kind: "smc_word", value: "0x2A0000" } }));
  assert.ok(checked.ok);
  if (checked.ok) assert.equal(checked.value.signalValue, "0x2a0000");
});

test("one shop is capped at the daily limit", async () => {
  const d1 = fakeD1();
  const env = { CASES_DB: d1 as unknown as D1Database };
  const now = new Date("2026-12-02T10:00:00Z");
  for (let i = 0; i < DAILY_LIMIT; i++) {
    const res = await handlePostCase(post(body()), env, licences, now);
    assert.equal(res.status, 200);
  }
  const over = await handlePostCase(post(body()), env, licences, now);
  assert.equal(over.status, 429);
  const tomorrow = await handlePostCase(post(body()), env, licences, new Date("2026-12-03T10:00:01Z"));
  assert.equal(tomorrow.status, 200);
});

test("without a database: POST says so (503), GET is an empty list", async () => {
  const res = await handlePostCase(post(body()), {}, licences);
  assert.equal(res.status, 503);
  const list = await (await handleGetCases({})).json() as { cases: unknown[] };
  assert.deepEqual(list.cases, []);
});
