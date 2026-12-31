import {
  AccountRuntimeConfigurationError,
  createAccountRuntime,
  readAccountRuntimeConfig,
  SupabaseAccountRepository,
} from "./account_runtime.ts";

function environment(
  values: Record<string, string> = {},
): { get(name: string): string | undefined } {
  return { get: (name) => values[name] };
}

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

const validEnvironment = {
  SUPABASE_URL: "https://project.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "service-role-key-that-is-at-least-thirty-two-bytes",
  LENS_CREDENTIAL_PEPPER: "credential-pepper-that-is-at-least-thirty-two-bytes",
  LENS_CREDENTIAL_PEPPER_VERSION: "1",
};

Deno.test("account runtime accepts only explicit server-side configuration", () => {
  const config = readAccountRuntimeConfig(environment(validEnvironment));
  expect(config.supabaseURL.hostname === "project.supabase.co", "expected exact Supabase origin");
  expect(config.credentialPepperVersion === "1", "expected versioned credential digest");
  expect(
    createAccountRuntime(environment(validEnvironment)).service !== null,
    "runtime should start",
  );

  for (
    const values of [
      { ...validEnvironment, SUPABASE_URL: "http://project.supabase.co" },
      { ...validEnvironment, SUPABASE_SERVICE_ROLE_KEY: "short" },
      { ...validEnvironment, LENS_CREDENTIAL_PEPPER: "short" },
      { ...validEnvironment, LENS_CREDENTIAL_PEPPER_VERSION: "invalid version" },
      {
        ...validEnvironment,
        LENS_PREVIOUS_CREDENTIAL_PEPPER: "previous-pepper-that-is-at-least-thirty-two-bytes",
      },
      {
        ...validEnvironment,
        LENS_PREVIOUS_CREDENTIAL_PEPPER_VERSION: "0",
      },
      {
        ...validEnvironment,
        LENS_PREVIOUS_CREDENTIAL_PEPPER: "previous-pepper-that-is-at-least-thirty-two-bytes",
        LENS_PREVIOUS_CREDENTIAL_PEPPER_VERSION: "1",
      },
    ]
  ) {
    let failure: unknown;
    try {
      readAccountRuntimeConfig(environment(values));
    } catch (error) {
      failure = error;
    }
    expect(failure instanceof AccountRuntimeConfigurationError, "invalid server config must fail");
  }
});

Deno.test("repository errors preserve specific lifecycle markers", async () => {
  for (const marker of ["lens_installation_conflict", "lens_account_inactive"]) {
    const client = {
      rpc: () => Promise.resolve({ data: null, error: { code: "P0001", message: marker } }),
    } as unknown as ConstructorParameters<typeof SupabaseAccountRepository>[0];
    const repository = new SupabaseAccountRepository(client);
    let failure: unknown;
    try {
      await repository.bootstrap({
        userId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
        sessionId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
        installationId: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
        secretDigest: "a".repeat(64),
        secretDigestVersion: "1",
        previousSecretDigest: null,
        previousSecretDigestVersion: null,
        instanceName: "Lens Mac",
        appVersion: "1.0",
        requestId: "request-id",
      });
    } catch (error) {
      failure = error;
    }
    expect(failure instanceof Error, "repository failures must remain errors");
    expect(failure.message.includes(marker), "the complete lifecycle marker must survive");
  }
});

Deno.test("bootstrap reads only the account from the database row", async () => {
  const client = {
    rpc: () =>
      Promise.resolve({
        data: [{ account_id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd", account_state: "active" }],
        error: null,
      }),
  } as unknown as ConstructorParameters<typeof SupabaseAccountRepository>[0];
  const snapshot = await new SupabaseAccountRepository(client).bootstrap({
    userId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
    sessionId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
    installationId: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
    secretDigest: "a".repeat(64),
    secretDigestVersion: "1",
    previousSecretDigest: null,
    previousSecretDigestVersion: null,
    instanceName: "Lens Mac",
    appVersion: "1.0",
    requestId: "request-id",
  });
  expect(snapshot.accountId === "dddddddd-dddd-4ddd-8ddd-dddddddddddd", "expected the account id");
  expect(snapshot.accountState === "active", "expected the account state");
});
