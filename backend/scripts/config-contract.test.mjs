import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const configPath = new URL("../supabase/config.toml", import.meta.url);
const templatePath = new URL("../supabase/templates/magic_link.html", import.meta.url);
const envExamplePath = new URL("../.env.example", import.meta.url);

test("Supabase config declares each TOML table once", async () => {
  const config = await readFile(configPath, "utf8");
  const tables = [...config.matchAll(/^\s*\[([^\[\]\r\n]+)\]\s*(?:#.*)?$/gm)].map((match) => match[1]);
  const duplicates = tables.filter((table, index) => tables.indexOf(table) !== index);

  assert.deepEqual([...new Set(duplicates)], []);
});

test("Supabase local auth matches the accepted Lens session contract", async () => {
  const config = await readFile(configPath, "utf8");

  assert.match(config, /project_id = "lens-backend"/);
  assert.match(config, /additional_redirect_urls = \["lens:\/\/auth\/callback\*\*"\]/);
  assert.match(config, /jwt_expiry = 3600/);
  assert.match(config, /enable_refresh_token_rotation = true/);
  assert.match(config, /refresh_token_reuse_interval = 10/);
  assert.match(config, /max_frequency = "60s"/);
  assert.match(config, /otp_length = 6/);
  assert.match(config, /otp_expiry = 600/);
  assert.doesNotMatch(config, /\[auth\.external\.apple\]/);
  assert.match(config, /\[functions\.health\]\s+verify_jwt = false/);
  assert.match(config, /\[functions\.account-bootstrap\]\s+verify_jwt = false/);
  assert.match(config, /\[functions\.account-delete\]\s+verify_jwt = false/);
  assert.doesNotMatch(config, /\[functions\.(billing|license)-/);
});

test("OTP template cannot be consumed by a link prefetcher", async () => {
  const template = await readFile(templatePath, "utf8");

  assert.match(template, /\{\{ \.Token \}\}/);
  assert.doesNotMatch(template, /ConfirmationURL/);
  assert.doesNotMatch(template, /<a\s/i);
});

test("tracked environment example contains no server secret", async () => {
  const envExample = await readFile(envExamplePath, "utf8");

  assert.doesNotMatch(envExample, /SUPABASE_SERVICE_ROLE_KEY\s*=/);
  assert.doesNotMatch(envExample, /LENS_AUTH_OTP\s*=/);
  assert.match(envExample, /SUPABASE_PUBLISHABLE_KEY=/);
  assert.match(envExample, /SUPABASE_AUTH_ISSUER=https:\/\/.*\/auth\/v1/);
  assert.match(envExample, /SUPABASE_JWT_AUDIENCE=authenticated/);
  assert.match(envExample, /LENS_API_BASE_URL=https:\/\/api\.lens\.whitehyun\.com/);
  assert.doesNotMatch(envExample, /LENS_BILLING_TEST_INSTALLATION_SECRET/);
});
