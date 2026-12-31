import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const migration = await readFile(
  new URL("../supabase/migrations/20260720070000_account_lifecycle.sql", import.meta.url),
  "utf8",
);
const freeTier = await readFile(
  new URL("../supabase/migrations/20261105090000_remove_paid_tier.sql", import.meta.url),
  "utf8",
);
const reconciler = await readFile(
  new URL("../supabase/functions/account-deletion-reconcile/index.ts", import.meta.url),
  "utf8",
);
const lifecycle = await readFile(
  new URL("../supabase/functions/_shared/account_lifecycle.ts", import.meta.url),
  "utf8",
);
const executableSQL = migration.replace(/--.*$/gm, "");

function functionBody(sql, name) {
  return sql.match(new RegExp(`create (?:or replace )?function public\\.${name}\\([\\s\\S]*?\\n\\$\\$;`))
    ?.[0] ?? "";
}

test("account schema keeps domain tables behind the service role", () => {
  for (
    const table of [
      "lens_accounts",
      "lens_installations",
      "account_deletion_jobs",
      "account_lifecycle_events",
    ]
  ) {
    assert.match(migration, new RegExp(`alter table public\\.${table} enable row level security`));
    assert.match(
      migration,
      new RegExp(`revoke all on table public\\.${table} from anon, authenticated`),
    );
  }
});

test("account schema stores credential digests instead of raw secrets", () => {
  assert.match(migration, /secret_digest text not null/);
  assert.match(migration, /secret_digest_version text not null/);
  assert.match(freeTier, /p_previous_secret_digest/);
  assert.doesNotMatch(migration, /installation_secret\s+text/i);
});

test("account schema does not duplicate CloudKit workspace or capture data", () => {
  assert.doesNotMatch(executableSQL, /create table .*\bspaces\b/i);
  assert.doesNotMatch(executableSQL, /create table .*\bcaptures\b/i);
  assert.doesNotMatch(executableSQL, /ckshare|cloudkit/i);
});

test("the free tier drops every license and billing table", () => {
  for (
    const table of [
      "entitlements",
      "license_activation_operations",
      "license_activation_leases",
      "account_activation_leases",
      "billing_checkout_sessions",
      "billing_contracts",
      "billing_webhook_events",
      "account_deletion_subscription_releases",
    ]
  ) {
    assert.match(freeTier, new RegExp(`drop table public\\.${table};`));
  }
  const recreated = ["lens_bootstrap_account", "lens_begin_account_deletion", "lens_claim_account_deletions"]
    .map((name) => functionBody(freeTier, name))
    .join("\n");
  assert.doesNotMatch(recreated, /entitlement|license|billing|subscription/i);
});

test("deletion jobs skip the provider-release step", () => {
  assert.match(freeTier, /set status = 'requested'[\s\S]*?where status = 'provider_released'/);
  assert.match(
    freeTier,
    /check \(status in \('requested', 'auth_delete_failed', 'auth_deleted', 'completed'\)\)/,
  );
  assert.match(
    functionBody(freeTier, "lens_mark_account_auth_deleted"),
    /status in \('requested', 'auth_delete_failed', 'auth_deleted'\)/,
  );
  assert.match(
    functionBody(freeTier, "lens_complete_account_deletion"),
    /job\.status <> 'auth_deleted'/,
  );
});

test("bootstrap event idempotency avoids PL/pgSQL output-column ambiguity", () => {
  const bootstrap = functionBody(freeTier, "lens_bootstrap_account");
  assert.match(bootstrap, /returns table \(\s+account_id uuid,/);
  assert.match(bootstrap, /insert into public\.account_lifecycle_events[\s\S]*?on conflict do nothing;/);
  assert.doesNotMatch(bootstrap, /on conflict \(account_id, event_type, request_id\)/);
});

test("account deletion emits a bodyless 204 response", () => {
  assert.match(lifecycle, /new Response\(null, \{\s*status: 204/);
  assert.doesNotMatch(lifecycle, /jsonResponse\(\{\}, 204/);
});

test("deletion reconciler resumes both sides of the Auth checkpoint", () => {
  assert.match(reconciler, /lens_claim_account_deletions/);
  assert.doesNotMatch(reconciler, /provider|subscription|license/i);
  assert.match(reconciler, /job\.status !== "auth_deleted"/);
  assert.match(reconciler, /auth\.admin\.deleteUser\(job\.userId, true\)/);
  assert.match(reconciler, /authError\.status !== 404/);
  assert.match(reconciler, /lens_mark_account_auth_deleted/);
  assert.match(reconciler, /lens_complete_account_deletion/);
  assert.match(reconciler, /lens_mark_account_deletion_failure/);
  assert.match(reconciler, /128 - suffix\.length/);
});
