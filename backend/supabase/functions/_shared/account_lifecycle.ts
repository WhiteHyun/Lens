import {
  type AuthenticatedRequestContext,
  AuthVerifier,
  type Principal,
  withAuthentication,
} from "./auth.ts";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const credentialVersionPattern = /^[A-Za-z0-9._-]{1,32}$/;
const requestBodyLimit = 16 * 1_024;
const defaultRecentAuthenticationSeconds = 5 * 60;

export interface AccountSnapshot {
  readonly accountId: string;
  readonly accountState: "active" | "deleting" | "deleted" | "suspended";
}

export interface InstallationProof {
  readonly installationId: string;
  readonly secretDigest: string;
  readonly secretDigestVersion: string;
  readonly previousSecretDigest: string | null;
  readonly previousSecretDigestVersion: string | null;
}

export interface BootstrapInput extends InstallationProof {
  readonly userId: string;
  readonly sessionId: string;
  readonly instanceName: string;
  readonly appVersion: string;
  readonly requestId: string;
}

export interface BeginDeletionInput extends InstallationProof {
  readonly userId: string;
  readonly sessionId: string;
  readonly requestId: string;
}

export interface DeletionJob {
  readonly id: string;
  readonly accountId: string;
  readonly status: "requested" | "auth_delete_failed" | "auth_deleted" | "completed";
}

export interface AccountRepository {
  bootstrap(input: BootstrapInput): Promise<AccountSnapshot>;
  beginDeletion(input: BeginDeletionInput): Promise<DeletionJob>;
  markAuthDeleted(jobId: string): Promise<void>;
  markDeletionFailure(jobId: string, errorCode: string, retryAfterSeconds: number): Promise<void>;
  completeDeletion(jobId: string, requestId: string): Promise<void>;
}

export interface AuthAdministrator {
  deleteUser(userId: string): Promise<void>;
}

export interface LifecycleServiceOptions {
  readonly credentialPepper: string;
  readonly credentialPepperVersion?: string;
  readonly previousCredentialPepper?: string;
  readonly previousCredentialPepperVersion?: string;
  readonly now?: () => number;
  readonly recentAuthenticationSeconds?: number;
}

export type LifecycleErrorCode =
  | "invalid_request"
  | "reauthentication_required"
  | "installation_invalid"
  | "account_inactive"
  | "identity_conflict"
  | "dependency_unavailable";

export class LifecycleFailure extends Error {
  constructor(
    readonly code: LifecycleErrorCode,
    readonly status: number,
  ) {
    super(code);
    this.name = "LifecycleFailure";
  }
}

const lifecycleMessages: Readonly<Record<LifecycleErrorCode, string>> = Object.freeze({
  invalid_request: "The request is invalid.",
  reauthentication_required: "Sign in again before performing this action.",
  installation_invalid: "The installation credential is invalid.",
  account_inactive: "The account is not active.",
  identity_conflict: "The resource is already linked to another account.",
  dependency_unavailable: "The account service is temporarily unavailable.",
});

export function lifecycleErrorResponse(error: LifecycleFailure, requestId: string): Response {
  return jsonResponse(
    { code: error.code, message: lifecycleMessages[error.code], requestId },
    error.status,
    requestId,
  );
}

function jsonResponse(body: unknown, status: number, requestId: string): Response {
  return new Response(status === 204 ? null : JSON.stringify(body), {
    status,
    headers: {
      "cache-control": "no-store",
      "content-type": "application/json; charset=utf-8",
      "x-request-id": requestId,
    },
  });
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

async function readBoundedJSON(request: Request): Promise<Record<string, unknown>> {
  const contentLength = request.headers.get("content-length");
  if (contentLength !== null) {
    const parsed = Number(contentLength);
    if (!Number.isSafeInteger(parsed) || parsed < 0 || parsed > requestBodyLimit) {
      throw new LifecycleFailure("invalid_request", 400);
    }
  }

  const reader = request.body?.getReader();
  if (!reader) throw new LifecycleFailure("invalid_request", 400);
  const chunks: Uint8Array[] = [];
  let byteCount = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      byteCount += value.byteLength;
      if (byteCount > requestBodyLimit) {
        await reader.cancel();
        throw new LifecycleFailure("invalid_request", 400);
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }

  const bytes = new Uint8Array(byteCount);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }

  try {
    const value: unknown = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    if (!isRecord(value)) throw new Error("not an object");
    return value;
  } catch (error) {
    if (error instanceof LifecycleFailure) throw error;
    throw new LifecycleFailure("invalid_request", 400);
  }
}

function requiredString(
  value: unknown,
  maximumLength: number,
  pattern?: RegExp,
): string {
  if (
    typeof value !== "string" ||
    value !== value.trim() ||
    value.length === 0 ||
    value.length > maximumLength ||
    (pattern !== undefined && !pattern.test(value))
  ) {
    throw new LifecycleFailure("invalid_request", 400);
  }
  return value;
}

function installationSecret(request: Request): string {
  const secret = request.headers.get("x-lens-installation-secret");
  if (
    secret === null ||
    secret !== secret.trim() ||
    secret.length < 32 ||
    secret.length > 256 ||
    Array.from(secret).some((character) => {
      const code = character.charCodeAt(0);
      return code <= 0x20 || code === 0x7f;
    })
  ) {
    throw new LifecycleFailure("installation_invalid", 403);
  }
  return secret;
}

function installationId(request: Request): string {
  const value = request.headers.get("x-lens-installation-id");
  if (value === null || !uuidPattern.test(value)) {
    throw new LifecycleFailure("installation_invalid", 403);
  }
  return value.toLowerCase();
}

async function hmacHex(pepper: string, domain: string, value: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(pepper),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(`${domain}\u0000${value}`),
  );
  return Array.from(new Uint8Array(signature), (byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function mapRepositoryError(error: unknown): LifecycleFailure {
  if (error instanceof LifecycleFailure) return error;
  const message = error instanceof Error ? error.message : "";
  if (message.includes("lens_installation_conflict")) {
    return new LifecycleFailure("identity_conflict", 409);
  }
  if (message.includes("lens_installation")) {
    return new LifecycleFailure("installation_invalid", 403);
  }
  if (message.includes("lens_account")) {
    return new LifecycleFailure("account_inactive", 403);
  }
  if (message.includes("duplicate") || message.includes("unique") || message.includes("23505")) {
    return new LifecycleFailure("identity_conflict", 409);
  }
  return new LifecycleFailure("dependency_unavailable", 503);
}

export class AccountLifecycleService {
  private readonly now: () => number;
  private readonly recentAuthenticationSeconds: number;
  private readonly credentialPepperVersion: string;

  constructor(
    private readonly repository: AccountRepository,
    private readonly authAdministrator: AuthAdministrator,
    private readonly options: LifecycleServiceOptions,
  ) {
    if (options.credentialPepper.length < 32) {
      throw new Error("The account credential pepper is invalid.");
    }
    this.credentialPepperVersion = options.credentialPepperVersion ?? "1";
    if (!credentialVersionPattern.test(this.credentialPepperVersion)) {
      throw new Error("The account credential pepper version is invalid.");
    }
    const hasPreviousPepper = options.previousCredentialPepper !== undefined;
    const hasPreviousVersion = options.previousCredentialPepperVersion !== undefined;
    if (
      hasPreviousPepper !== hasPreviousVersion ||
      (options.previousCredentialPepper?.length ?? 32) < 32 ||
      (options.previousCredentialPepperVersion !== undefined &&
        (!credentialVersionPattern.test(options.previousCredentialPepperVersion) ||
          options.previousCredentialPepperVersion === this.credentialPepperVersion))
    ) {
      throw new Error("The previous account credential pepper is invalid.");
    }
    this.now = options.now ?? Date.now;
    this.recentAuthenticationSeconds = options.recentAuthenticationSeconds ??
      defaultRecentAuthenticationSeconds;
  }

  async bootstrap(
    principal: Principal,
    request: Request,
    requestId: string,
  ): Promise<AccountSnapshot> {
    const body = await readBoundedJSON(request);
    const proof = await this.installationProof(request);
    try {
      return await this.repository.bootstrap({
        ...proof,
        userId: principal.userId,
        sessionId: principal.sessionId,
        instanceName: requiredString(body.instanceName, 128),
        appVersion: requiredString(body.appVersion, 64),
        requestId,
      });
    } catch (error) {
      throw mapRepositoryError(error);
    }
  }

  async deleteAccount(
    principal: Principal,
    request: Request,
    requestId: string,
  ): Promise<void> {
    this.requireRecentAuthentication(principal);
    const body = await readBoundedJSON(request);
    if (body.confirmation !== "DELETE") {
      throw new LifecycleFailure("invalid_request", 400);
    }
    const proof = await this.installationProof(request);

    let job: DeletionJob;
    try {
      job = await this.repository.beginDeletion({
        ...proof,
        userId: principal.userId,
        sessionId: principal.sessionId,
        requestId,
      });
    } catch (error) {
      throw mapRepositoryError(error);
    }
    if (job.status === "completed") return;

    if (job.status !== "auth_deleted") {
      try {
        await this.authAdministrator.deleteUser(principal.userId);
      } catch {
        await this.recordDeletionFailure(job.id, "auth_delete_failed");
        throw new LifecycleFailure("dependency_unavailable", 503);
      }

      try {
        await this.repository.markAuthDeleted(job.id);
      } catch (error) {
        await this.recordDeletionFailure(job.id, "auth_checkpoint_failed");
        throw mapRepositoryError(error);
      }
    }

    try {
      await this.repository.completeDeletion(job.id, requestId);
    } catch (error) {
      await this.recordDeletionFailure(job.id, "domain_completion_failed");
      throw mapRepositoryError(error);
    }
  }

  private async recordDeletionFailure(jobId: string, errorCode: string): Promise<void> {
    try {
      await this.repository.markDeletionFailure(jobId, errorCode, 60);
    } catch {
      return;
    }
  }

  private async installationProof(request: Request): Promise<InstallationProof> {
    const secret = installationSecret(request);
    return {
      installationId: installationId(request),
      secretDigest: await hmacHex(
        this.options.credentialPepper,
        "installation-secret",
        secret,
      ),
      secretDigestVersion: this.credentialPepperVersion,
      previousSecretDigest: this.options.previousCredentialPepper
        ? await hmacHex(this.options.previousCredentialPepper, "installation-secret", secret)
        : null,
      previousSecretDigestVersion: this.options.previousCredentialPepperVersion ?? null,
    };
  }

  private requireRecentAuthentication(principal: Principal): void {
    const age = principal.authenticatedAt === null
      ? Number.POSITIVE_INFINITY
      : Math.floor(this.now() / 1_000) - principal.authenticatedAt;
    if (age < 0 || age > this.recentAuthenticationSeconds) {
      throw new LifecycleFailure("reauthentication_required", 401);
    }
  }
}

type ProtectedOperation = (
  request: Request,
  context: AuthenticatedRequestContext,
) => Promise<Response>;

function protectedHandler(
  verifier: AuthVerifier,
  method: "GET" | "POST",
  operation: ProtectedOperation,
): (request: Request) => Promise<Response> {
  return withAuthentication(verifier, async (request, context) => {
    if (request.method !== method) {
      return new Response(
        JSON.stringify({
          code: "method_not_allowed",
          message: `Only ${method} is supported.`,
          requestId: context.requestId,
        }),
        {
          status: 405,
          headers: {
            allow: method,
            "cache-control": "no-store",
            "content-type": "application/json; charset=utf-8",
            "x-request-id": context.requestId,
          },
        },
      );
    }
    try {
      return await operation(request, context);
    } catch (error) {
      if (error instanceof LifecycleFailure) {
        return lifecycleErrorResponse(error, context.requestId);
      }
      return lifecycleErrorResponse(
        new LifecycleFailure("dependency_unavailable", 503),
        context.requestId,
      );
    }
  });
}

export function createBootstrapHandler(
  verifier: AuthVerifier,
  service: AccountLifecycleService,
): (request: Request) => Promise<Response> {
  return protectedHandler(verifier, "POST", async (request, context) => {
    const snapshot = await service.bootstrap(context.principal, request, context.requestId);
    return jsonResponse(
      { account: { id: snapshot.accountId, state: snapshot.accountState } },
      200,
      context.requestId,
    );
  });
}

export function createAccountDeletionHandler(
  verifier: AuthVerifier,
  service: AccountLifecycleService,
): (request: Request) => Promise<Response> {
  return protectedHandler(verifier, "POST", async (request, context) => {
    await service.deleteAccount(context.principal, request, context.requestId);
    return new Response(null, {
      status: 204,
      headers: {
        "cache-control": "no-store",
        "x-request-id": context.requestId,
      },
    });
  });
}
