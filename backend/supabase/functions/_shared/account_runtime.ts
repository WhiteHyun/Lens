import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { AuthVerifier } from "./auth.ts";
import {
  AccountLifecycleService,
  type AccountRepository,
  type AccountSnapshot,
  type AuthAdministrator,
  type BeginDeletionInput,
  type BootstrapInput,
  type DeletionJob,
} from "./account_lifecycle.ts";

export interface EnvironmentReader {
  get(name: string): string | undefined;
}

export interface AccountRuntimeConfig {
  readonly supabaseURL: URL;
  readonly serviceRoleKey: string;
  readonly credentialPepper: string;
  readonly credentialPepperVersion: string;
  readonly previousCredentialPepper: string | null;
  readonly previousCredentialPepperVersion: string | null;
}

export class AccountRuntimeConfigurationError extends Error {
  constructor() {
    super("Lens account runtime configuration is invalid.");
    this.name = "AccountRuntimeConfigurationError";
  }
}

function parseURL(value: string): URL {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new AccountRuntimeConfigurationError();
  }
  const isLocal = url.protocol === "http:" &&
    ["localhost", "127.0.0.1", "[::1]", "::1"].includes(url.hostname);
  if (
    (url.protocol !== "https:" && !isLocal) ||
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    (url.pathname !== "/" && url.pathname !== "")
  ) {
    throw new AccountRuntimeConfigurationError();
  }
  return url;
}

function credentialVersion(value: string | undefined): string {
  const trimmed = value?.trim();
  if (!trimmed || !/^[A-Za-z0-9._-]{1,32}$/.test(trimmed)) {
    throw new AccountRuntimeConfigurationError();
  }
  return trimmed;
}

export function readAccountRuntimeConfig(
  environment: EnvironmentReader = Deno.env,
): AccountRuntimeConfig {
  const urlValue = environment.get("SUPABASE_URL")?.trim();
  const serviceRoleKey = environment.get("SUPABASE_SERVICE_ROLE_KEY")?.trim();
  const credentialPepper = environment.get("LENS_CREDENTIAL_PEPPER")?.trim();
  const credentialPepperVersion = credentialVersion(
    environment.get("LENS_CREDENTIAL_PEPPER_VERSION"),
  );
  const previousCredentialPepper = environment.get("LENS_PREVIOUS_CREDENTIAL_PEPPER")?.trim() ||
    null;
  const previousCredentialPepperVersionValue = environment
    .get("LENS_PREVIOUS_CREDENTIAL_PEPPER_VERSION")?.trim() || null;
  const previousCredentialPepperVersion = previousCredentialPepperVersionValue
    ? credentialVersion(previousCredentialPepperVersionValue)
    : null;
  if (
    !urlValue ||
    !serviceRoleKey ||
    serviceRoleKey.length < 32 ||
    !credentialPepper ||
    credentialPepper.length < 32 ||
    (previousCredentialPepper === null) !== (previousCredentialPepperVersion === null) ||
    (previousCredentialPepper !== null && previousCredentialPepper.length < 32) ||
    previousCredentialPepperVersion === credentialPepperVersion
  ) {
    throw new AccountRuntimeConfigurationError();
  }
  return Object.freeze({
    supabaseURL: parseURL(urlValue),
    serviceRoleKey,
    credentialPepper,
    credentialPepperVersion,
    previousCredentialPepper,
    previousCredentialPepperVersion,
  });
}

function repositoryError(error: { code?: string; message?: string }): Error {
  const code = error.code ?? "repository_error";
  const knownMarker = [
    "lens_installation_conflict",
    "lens_installation_invalid",
    "lens_account_inactive",
    "lens_account_missing",
    "lens_auth_deletion_incomplete",
    "lens_deletion_job_missing",
  ].find((marker) => error.message?.includes(marker));
  return new Error(`${code}:${knownMarker ?? "repository_error"}`);
}

function singleRow(value: unknown): Record<string, unknown> {
  if (!Array.isArray(value) || value.length !== 1) throw new Error("repository_error");
  const row = value[0];
  if (typeof row !== "object" || row === null || Array.isArray(row)) {
    throw new Error("repository_error");
  }
  return row as Record<string, unknown>;
}

function requiredString(value: unknown, allowed?: ReadonlySet<string>): string {
  if (typeof value !== "string" || value.length === 0 || (allowed && !allowed.has(value))) {
    throw new Error("repository_error");
  }
  return value;
}

const accountStates = new Set(["active", "deleting", "deleted", "suspended"]);
const deletionStatuses = new Set(["requested", "auth_delete_failed", "auth_deleted", "completed"]);

export class SupabaseAccountRepository implements AccountRepository {
  constructor(private readonly client: SupabaseClient) {}

  async bootstrap(input: BootstrapInput): Promise<AccountSnapshot> {
    const { data, error } = await this.client.rpc("lens_bootstrap_account", {
      p_user_id: input.userId,
      p_session_id: input.sessionId,
      p_installation_id: input.installationId,
      p_secret_digest: input.secretDigest,
      p_secret_digest_version: input.secretDigestVersion,
      p_previous_secret_digest: input.previousSecretDigest,
      p_previous_secret_digest_version: input.previousSecretDigestVersion,
      p_instance_name: input.instanceName,
      p_app_version: input.appVersion,
      p_request_id: input.requestId,
    });
    if (error) throw repositoryError(error);
    const row = singleRow(data);
    return Object.freeze({
      accountId: requiredString(row.account_id),
      accountState: requiredString(
        row.account_state,
        accountStates,
      ) as AccountSnapshot["accountState"],
    });
  }

  async beginDeletion(input: BeginDeletionInput): Promise<DeletionJob> {
    const { data, error } = await this.client.rpc("lens_begin_account_deletion", {
      p_user_id: input.userId,
      p_session_id: input.sessionId,
      p_installation_id: input.installationId,
      p_secret_digest: input.secretDigest,
      p_secret_digest_version: input.secretDigestVersion,
      p_previous_secret_digest: input.previousSecretDigest,
      p_previous_secret_digest_version: input.previousSecretDigestVersion,
      p_request_id: input.requestId,
    });
    if (error) throw repositoryError(error);
    const row = singleRow(data);
    return Object.freeze({
      id: requiredString(row.job_id),
      accountId: requiredString(row.account_id),
      status: requiredString(row.job_status, deletionStatuses) as DeletionJob["status"],
    });
  }

  async markDeletionFailure(
    jobId: string,
    errorCode: string,
    retryAfterSeconds: number,
  ): Promise<void> {
    const { error } = await this.client.rpc("lens_mark_account_deletion_failure", {
      p_job_id: jobId,
      p_error_code: errorCode,
      p_retry_after_seconds: retryAfterSeconds,
    });
    if (error) throw repositoryError(error);
  }

  async markAuthDeleted(jobId: string): Promise<void> {
    const { error } = await this.client.rpc("lens_mark_account_auth_deleted", {
      p_job_id: jobId,
    });
    if (error) throw repositoryError(error);
  }

  async completeDeletion(jobId: string, requestId: string): Promise<void> {
    const { error } = await this.client.rpc("lens_complete_account_deletion", {
      p_job_id: jobId,
      p_request_id: requestId,
    });
    if (error) throw repositoryError(error);
  }
}

export class SupabaseAuthAdministrator implements AuthAdministrator {
  constructor(private readonly client: SupabaseClient) {}

  async deleteUser(userId: string): Promise<void> {
    const { error } = await this.client.auth.admin.deleteUser(userId, true);
    if (error && error.status !== 404) throw new Error("auth_delete_failed");
  }
}

export interface AccountRuntime {
  readonly verifier: AuthVerifier;
  readonly service: AccountLifecycleService;
}

export function createAccountRuntime(
  environment: EnvironmentReader = Deno.env,
): AccountRuntime {
  const config = readAccountRuntimeConfig(environment);
  const client = createClient(config.supabaseURL.toString(), config.serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  return Object.freeze({
    verifier: AuthVerifier.fromEnvironment(environment),
    service: new AccountLifecycleService(
      new SupabaseAccountRepository(client),
      new SupabaseAuthAdministrator(client),
      {
        credentialPepper: config.credentialPepper,
        credentialPepperVersion: config.credentialPepperVersion,
        previousCredentialPepper: config.previousCredentialPepper ?? undefined,
        previousCredentialPepperVersion: config.previousCredentialPepperVersion ?? undefined,
      },
    ),
  });
}
