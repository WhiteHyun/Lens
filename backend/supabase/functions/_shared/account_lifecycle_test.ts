import {
  AccountLifecycleService,
  type AccountRepository,
  type AccountSnapshot,
  type AuthAdministrator,
  type BeginDeletionInput,
  type BootstrapInput,
  type DeletionJob,
  LifecycleFailure,
} from "./account_lifecycle.ts";
import type { Principal } from "./auth.ts";

const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const sessionId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const installationId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const now = 1_800_000_000_000;
const principal: Principal = Object.freeze({
  userId,
  sessionId,
  role: "authenticated",
  authenticatedAt: Math.floor(now / 1_000) - 60,
  issuedAt: Math.floor(now / 1_000) - 60,
  expiresAt: Math.floor(now / 1_000) + 3_600,
});

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function request(body: Record<string, unknown>): Request {
  return new Request("https://api.lens.test/v1/account/bootstrap", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-lens-installation-id": installationId,
      "x-lens-installation-secret": "installation-secret-with-at-least-32-bytes",
    },
    body: JSON.stringify(body),
  });
}

class RepositoryProbe implements AccountRepository {
  bootstrapInputs: BootstrapInput[] = [];
  deletionInputs: BeginDeletionInput[] = [];
  deletionFailures: string[] = [];
  completedDeletionIDs: string[] = [];
  authDeletedIDs: string[] = [];
  deletionStatus: DeletionJob["status"] = "requested";
  shouldFailDeletionCompletion = false;
  shouldFailAuthCheckpoint = false;

  async bootstrap(input: BootstrapInput): Promise<AccountSnapshot> {
    this.bootstrapInputs.push(input);
    return await Promise.resolve({
      accountId: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
      accountState: "active",
    });
  }

  async beginDeletion(input: BeginDeletionInput): Promise<DeletionJob> {
    this.deletionInputs.push(input);
    return await Promise.resolve({
      id: "ffffffff-ffff-4fff-8fff-ffffffffffff",
      accountId: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
      status: this.deletionStatus,
    });
  }

  async markDeletionFailure(jobId: string): Promise<void> {
    this.deletionFailures.push(jobId);
    if (this.deletionStatus !== "auth_deleted") {
      this.deletionStatus = "auth_delete_failed";
    }
    await Promise.resolve();
  }

  async markAuthDeleted(jobId: string): Promise<void> {
    if (this.shouldFailAuthCheckpoint) throw new Error("checkpoint unavailable");
    this.authDeletedIDs.push(jobId);
    this.deletionStatus = "auth_deleted";
    await Promise.resolve();
  }

  async completeDeletion(jobId: string): Promise<void> {
    if (this.shouldFailDeletionCompletion) throw new Error("domain unavailable");
    this.completedDeletionIDs.push(jobId);
    this.deletionStatus = "completed";
    await Promise.resolve();
  }
}

class AuthAdministratorProbe implements AuthAdministrator {
  deletionCount = 0;
  shouldFail = false;

  async deleteUser(): Promise<void> {
    this.deletionCount += 1;
    if (this.shouldFail) throw new Error("unavailable");
    await Promise.resolve();
  }
}

function makeService(
  repository = new RepositoryProbe(),
  administrator = new AuthAdministratorProbe(),
): {
  service: AccountLifecycleService;
  repository: RepositoryProbe;
  administrator: AuthAdministratorProbe;
} {
  return {
    service: new AccountLifecycleService(repository, administrator, {
      credentialPepper: "test-pepper-that-is-longer-than-thirty-two-bytes",
      now: () => now,
    }),
    repository,
    administrator,
  };
}

Deno.test("account bootstrap is idempotent at the stable identity and installation boundary", async () => {
  const { service, repository } = makeService();
  const body = { instanceName: "Lens Mac", appVersion: "1.0 (1)" };

  const first = await service.bootstrap(principal, request(body), "request-1");
  const second = await service.bootstrap(principal, request(body), "request-2");

  expect(first.accountId === second.accountId, "bootstrap should resolve the same account");
  expect(repository.bootstrapInputs.length === 2, "both requests should reach the idempotent RPC");
  expect(
    repository.bootstrapInputs[0].secretDigest === repository.bootstrapInputs[1].secretDigest,
    "the same installation credential should have a stable digest",
  );
  expect(
    repository.bootstrapInputs[0].secretDigest !== "installation-secret-with-at-least-32-bytes",
    "the raw installation secret must not reach storage",
  );
});

Deno.test("credential rotation submits current and previous digest identities", async () => {
  const repository = new RepositoryProbe();
  const service = new AccountLifecycleService(repository, new AuthAdministratorProbe(), {
    credentialPepper: "current-test-pepper-that-is-longer-than-thirty-two-bytes",
    credentialPepperVersion: "2",
    previousCredentialPepper: "previous-test-pepper-that-is-longer-than-thirty-two-bytes",
    previousCredentialPepperVersion: "1",
    now: () => now,
  });

  await service.bootstrap(
    principal,
    request({ instanceName: "Lens Mac", appVersion: "1.0 (1)" }),
    "rotation-bootstrap",
  );

  const bootstrap = repository.bootstrapInputs[0];
  expect(
    bootstrap.secretDigestVersion === "2",
    "the current installation digest must be versioned",
  );
  expect(
    bootstrap.previousSecretDigestVersion === "1",
    "the previous installation version must overlap",
  );
  expect(
    bootstrap.secretDigest !== bootstrap.previousSecretDigest,
    "pepper rotation must derive distinct proofs",
  );
});

Deno.test("account deletion requires recent authentication", async () => {
  const { service, repository } = makeService();
  const stalePrincipal = {
    ...principal,
    authenticatedAt: Math.floor(now / 1_000) - 301,
    issuedAt: Math.floor(now / 1_000),
  };

  let failure: unknown;
  try {
    await service.deleteAccount(
      stalePrincipal,
      request({ confirmation: "DELETE" }),
      "stale-delete",
    );
  } catch (error) {
    failure = error;
  }
  expect(failure instanceof LifecycleFailure, "stale auth should fail with a lifecycle error");
  expect(failure.code === "reauthentication_required", "stale auth should require sign-in");
  expect(repository.deletionInputs.length === 0, "stale auth must fail before deletion mutation");
});

Deno.test("account deletion records a retryable failure and converges on retry", async () => {
  const repository = new RepositoryProbe();
  const administrator = new AuthAdministratorProbe();
  administrator.shouldFail = true;
  const { service } = makeService(repository, administrator);

  let firstFailure: unknown;
  try {
    await service.deleteAccount(principal, request({ confirmation: "DELETE" }), "delete-1");
  } catch (error) {
    firstFailure = error;
  }
  expect(firstFailure instanceof LifecycleFailure, "dependency failure should be stable");
  expect(repository.deletionFailures.length === 1, "failed Auth deletion should be persisted");

  administrator.shouldFail = false;
  await service.deleteAccount(principal, request({ confirmation: "DELETE" }), "delete-2");

  expect(administrator.deletionCount === 2, "the retry should call Auth administration again");
  expect(
    repository.authDeletedIDs.length === 1,
    "Auth deletion should become a durable checkpoint",
  );
  expect(repository.completedDeletionIDs.length === 1, "the retry should complete domain cleanup");
});

Deno.test("account deletion schedules recovery when the Auth checkpoint cannot be stored", async () => {
  const repository = new RepositoryProbe();
  repository.shouldFailAuthCheckpoint = true;
  const administrator = new AuthAdministratorProbe();
  const { service } = makeService(repository, administrator);

  let failure: unknown;
  try {
    await service.deleteAccount(
      principal,
      request({ confirmation: "DELETE" }),
      "delete-checkpoint-failure",
    );
  } catch (error) {
    failure = error;
  }

  expect(failure instanceof LifecycleFailure, "checkpoint failure should use the stable contract");
  expect(administrator.deletionCount === 1, "Auth deletion should have completed once");
  expect(repository.deletionStatus === "auth_delete_failed", "the worker must be able to claim it");
  expect(repository.deletionFailures.length === 1, "the retry schedule should be recorded");
});

Deno.test("account deletion resumes after the durable Auth deletion checkpoint", async () => {
  const repository = new RepositoryProbe();
  repository.deletionStatus = "auth_deleted";
  const administrator = new AuthAdministratorProbe();
  const { service } = makeService(repository, administrator);

  await service.deleteAccount(principal, request({ confirmation: "DELETE" }), "delete-resume");

  expect(administrator.deletionCount === 0, "a completed Auth deletion must not be repeated");
  expect(repository.completedDeletionIDs.length === 1, "domain cleanup should resume directly");
});

Deno.test("domain cleanup failure preserves the Auth deletion checkpoint", async () => {
  const repository = new RepositoryProbe();
  repository.deletionStatus = "auth_deleted";
  repository.shouldFailDeletionCompletion = true;
  const administrator = new AuthAdministratorProbe();
  const { service } = makeService(repository, administrator);

  let failure: unknown;
  try {
    await service.deleteAccount(
      principal,
      request({ confirmation: "DELETE" }),
      "delete-domain-fail",
    );
  } catch (error) {
    failure = error;
  }

  expect(
    failure instanceof LifecycleFailure,
    "domain cleanup failure should use the stable contract",
  );
  expect(repository.deletionStatus === "auth_deleted", "Auth deletion must remain durable");
  expect(repository.deletionFailures.length === 1, "the retry schedule must be recorded");
  expect(administrator.deletionCount === 0, "the deleted Auth identity must not be called again");
});

Deno.test("account deletion requires explicit confirmation", async () => {
  const { service, repository } = makeService();
  let failure: unknown;
  try {
    await service.deleteAccount(principal, request({ confirmation: "delete" }), "delete-invalid");
  } catch (error) {
    failure = error;
  }
  expect(failure instanceof LifecycleFailure, "invalid confirmation should fail");
  expect(failure.code === "invalid_request", "confirmation should use the request contract");
  expect(repository.deletionInputs.length === 0, "invalid confirmation must not touch storage");
});
