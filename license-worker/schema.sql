-- Real cases sent by shops from the app (« Noter ce qui a réglé ce téléphone »).
--
-- Created once, with Sam's go (it touches his Cloudflare account):
--   npx wrangler d1 create icrashdiag-cases          -> paste the database_id in wrangler.toml
--   npx wrangler d1 execute icrashdiag-cases --remote --file=schema.sql
--
-- WHY D1 and not the COMMUNITY KV: KV cannot count or filter (the thumbs vote kept one JSON
-- tally per pattern, and individual votes expired after 60 days). A case is a fact that must
-- stay, be counted per code and model, and be published or held for review.
--
-- No free text, no log, no phone name, no customer: only the fields the app counts.
CREATE TABLE IF NOT EXISTS cases (
  id           TEXT PRIMARY KEY,          -- chosen by the app (UUID): a resend is a no-op
  shop         TEXT NOT NULL,             -- sha256 of the licence key (or of the device id)
  model        TEXT NOT NULL,             -- product identifier, iPhone15,4
  signal_kind  TEXT NOT NULL,             -- smc_word | smc_key | missing_sensor
  signal_value TEXT NOT NULL,             -- 0x200000, TB0T, mic1
  part         TEXT,                      -- part-reference id, NULL = no part
  action       TEXT NOT NULL,
  part_kind    TEXT NOT NULL,
  outcome      TEXT NOT NULL,             -- fixed | not_fixed
  month        TEXT NOT NULL,             -- YYYY-MM
  accepted     INTEGER NOT NULL DEFAULT 0, -- 1 = published (licensed shop or reviewed)
  received_at  TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS cases_published ON cases (accepted, model, signal_value);
CREATE INDEX IF NOT EXISTS cases_by_shop ON cases (shop, received_at);
