import { exportJWK, generateKeyPair, SignJWT } from "jose";
import {
  AuthConfigurationError,
  AuthFailure,
  type AuthRuntimeConfig,
  AuthVerifier,
  lensAPIErrorResponse,
  readAuthRuntimeConfig,
  withAuthentication,
} from "./auth.ts";

const issuer = "https://lens-test.supabase.co/auth/v1";
const audience = "authenticated";
const userID = "11111111-1111-4111-8111-111111111111";
const sessionID = "22222222-2222-4222-8222-222222222222";
const otherUserID = "33333333-3333-4333-8333-333333333333";

type PrivateKey = Awaited<ReturnType<typeof generateKeyPair>>["privateKey"];
type PublicJwk = Awaited<ReturnType<typeof exportJWK>> & {
  alg: "ES256";
  key_ops: ["verify"];
  kid: string;
  use: "sig";
};

interface FixtureKey {
  readonly privateKey: PrivateKey;
  readonly publicJwk: PublicJwk;
}

interface TokenOptions {
  readonly tokenIssuer?: string;
  readonly tokenAudience?: string;
  readonly tokenUserID?: string;
  readonly tokenSessionID?: string;
  readonly role?: string;
  readonly authenticatedAt?: number;
  readonly issuedAt?: number;
  readonly notBefore?: number;
  readonly expiresAt?: number;
}

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function environment(values: Record<string, string> = {}) {
  return { get: (name: string) => values[name] };
}

function testConfig(): AuthRuntimeConfig {
  return Object.freeze({
    issuer,
    audience,
    jwksUrl: new URL(`${issuer}/.well-known/jwks.json`),
    algorithm: "ES256",
  });
}

async function makeKey(kid: string): Promise<FixtureKey> {
  const { privateKey, publicKey } = await generateKeyPair("ES256", { extractable: true });
  const publicJwk = {
    ...await exportJWK(publicKey),
    alg: "ES256" as const,
    key_ops: ["verify"] as ["verify"],
    kid,
    use: "sig" as const,
  };
  return { privateKey, publicJwk };
}

async function makeToken(
  key: FixtureKey,
  nowSeconds: number,
  options: TokenOptions = {},
): Promise<string> {
  return await new SignJWT({
    role: options.role ?? "authenticated",
    session_id: options.tokenSessionID ?? sessionID,
    amr: [{ method: "otp", timestamp: options.authenticatedAt ?? nowSeconds }],
  })
    .setProtectedHeader({ alg: "ES256", kid: key.publicJwk.kid, typ: "JWT" })
    .setIssuer(options.tokenIssuer ?? issuer)
    .setAudience(options.tokenAudience ?? audience)
    .setSubject(options.tokenUserID ?? userID)
    .setIssuedAt(options.issuedAt ?? nowSeconds)
    .setNotBefore(options.notBefore ?? nowSeconds - 1)
    .setExpirationTime(options.expiresAt ?? nowSeconds + 3_600)
    .sign(key.privateKey);
}

function tamperSignature(token: string): string {
  const parts = token.split(".");
  const signature = parts[2];
  const replacement = signature.startsWith("A") ? "B" : "A";
  parts[2] = `${replacement}${signature.slice(1)}`;
  return parts.join(".");
}

class JwksEndpoint {
  keys: PublicJwk[];
  requestCount = 0;
  unavailable = false;
  maxAgeSeconds = 600;
  cacheControl: string | undefined;

  constructor(keys: PublicJwk[]) {
    this.keys = keys;
  }

  readonly fetcher = (): Promise<Response> => {
    this.requestCount += 1;
    if (this.unavailable) return Promise.reject(new Error("JWKS unavailable"));
    return Promise.resolve(
      new Response(JSON.stringify({ keys: this.keys }), {
        headers: {
          "cache-control": this.cacheControl ?? `public, max-age=${this.maxAgeSeconds}`,
          "content-type": "application/json",
        },
      }),
    );
  };
}

function verifier(
  endpoint: JwksEndpoint,
  now: () => number,
  options: {
    readonly staleWindowMilliseconds?: number;
    readonly forcedRefreshCooldownMilliseconds?: number;
  } = {},
): AuthVerifier {
  return new AuthVerifier(testConfig(), {
    fetcher: endpoint.fetcher as typeof fetch,
    now,
    ...options,
  });
}

async function expectAuthFailure(
  operation: Promise<unknown>,
  code: string,
  status: number,
): Promise<void> {
  let thrown: unknown;
  try {
    await operation;
  } catch (error) {
    thrown = error;
  }
  expect(thrown instanceof AuthFailure, `expected AuthFailure for ${code}`);
  expect(thrown.code === code, `expected ${code}, got ${thrown.code}`);
  expect(thrown.status === status, `expected status ${status}, got ${thrown.status}`);
}

Deno.test("auth runtime config requires an exact Supabase issuer", () => {
  const config = readAuthRuntimeConfig(environment({
    SUPABASE_AUTH_ISSUER: issuer,
  }));
  expect(config.issuer === issuer, "issuer must remain exact");
  expect(config.audience === audience, "audience should default to authenticated");
  expect(
    config.jwksUrl.toString() === `${issuer}/.well-known/jwks.json`,
    "JWKS URL should derive from the issuer",
  );

  const local = readAuthRuntimeConfig(environment({
    SUPABASE_AUTH_ISSUER: "http://127.0.0.1:54321/auth/v1",
    SUPABASE_JWT_AUDIENCE: "authenticated",
  }));
  expect(local.issuer.startsWith("http://127.0.0.1"), "local HTTP should be accepted");
  const localIPv6 = readAuthRuntimeConfig(environment({
    SUPABASE_AUTH_ISSUER: "http://[::1]:54321/auth/v1",
  }));
  expect(localIPv6.issuer.includes("[::1]"), "bracketed IPv6 loopback should be accepted");

  for (
    const invalidIssuer of [
      "http://lens-test.supabase.co/auth/v1",
      "https://lens-test.supabase.co/auth/v1/",
      "https://lens-test.supabase.co/not-auth",
    ]
  ) {
    let thrown: unknown;
    try {
      readAuthRuntimeConfig(environment({ SUPABASE_AUTH_ISSUER: invalidIssuer }));
    } catch (error) {
      thrown = error;
    }
    expect(thrown instanceof AuthConfigurationError, `${invalidIssuer} should be rejected`);
  }
});

Deno.test("auth runtime config derives the hosted issuer from Supabase URL", () => {
  const hosted = readAuthRuntimeConfig(environment({
    SUPABASE_URL: "https://lens-test.supabase.co",
  }));
  expect(hosted.issuer === issuer, "hosted issuer should derive from Supabase URL");
  expect(hosted.audience === audience, "derived issuer should keep the default audience");

  const local = readAuthRuntimeConfig(environment({
    SUPABASE_URL: "http://127.0.0.1:54321",
  }));
  expect(
    local.issuer === "http://127.0.0.1:54321/auth/v1",
    "local issuer should derive from the local Supabase URL",
  );

  for (
    const invalidSupabaseURL of [
      "http://lens-test.supabase.co",
      "https://lens-test.supabase.co/rest/v1",
      "https://user@lens-test.supabase.co",
    ]
  ) {
    let thrown: unknown;
    try {
      readAuthRuntimeConfig(environment({ SUPABASE_URL: invalidSupabaseURL }));
    } catch (error) {
      thrown = error;
    }
    expect(thrown instanceof AuthConfigurationError, `${invalidSupabaseURL} should be rejected`);
  }
});

Deno.test("valid JWT produces an immutable Principal and ignores body identity", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("current-key");
  const endpoint = new JwksEndpoint([key.publicJwk]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds);
  const token = await makeToken(key, nowSeconds);

  const principal = await authVerifier.verifyToken(token);
  expect(principal.userId === userID, "principal must use the verified subject");
  expect(principal.sessionId === sessionID, "principal must use the verified session");
  expect(principal.authenticatedAt === nowSeconds, "principal must preserve interactive auth time");
  expect(Object.isFrozen(principal), "principal must be immutable");

  const handler = withAuthentication(authVerifier, async (request, context) => {
    const untrustedBody = await request.json();
    expect(
      untrustedBody.userId === otherUserID,
      "fixture should contain an attacker-controlled ID",
    );
    return Response.json({ userId: context.principal.userId });
  });
  const response = await handler(
    new Request("https://api.lens.test/v1/account/bootstrap", {
      method: "POST",
      headers: {
        authorization: `Bearer ${token}`,
        "content-type": "application/json",
        "x-request-id": "request-verified-principal",
      },
      body: JSON.stringify({ userId: otherUserID }),
    }),
  );

  expect(response.status === 200, "protected handler should succeed");
  expect((await response.json()).userId === userID, "handler must use only verified identity");
  expect(endpoint.requestCount === 1, "valid cached key should fetch once");
});

Deno.test("missing and malformed Bearer headers return stable 401 errors", async () => {
  const key = await makeKey("header-key");
  const endpoint = new JwksEndpoint([key.publicJwk]);
  const authVerifier = verifier(endpoint, Date.now);
  const handler = withAuthentication(authVerifier, () => Response.json({ ok: true }));

  const missing = await handler(new Request("https://api.lens.test/v1/account"));
  expect(missing.status === 401, "missing token should return 401");
  const missingBody = await missing.json();
  expect(missingBody.code === "missing_token", "missing token code should be stable");
  expect(typeof missingBody.requestId === "string", "error should include a request ID");

  const malformed = await handler(
    new Request("https://api.lens.test/v1/account", {
      headers: {
        authorization: "bearer not-a-jwt",
        "x-request-id": "request-malformed-token",
      },
    }),
  );
  expect(malformed.status === 401, "malformed token should return 401");
  const malformedBody = await malformed.json();
  expect(malformedBody.code === "invalid_token", "malformed token code should be stable");
  expect(
    malformedBody.requestId === "request-malformed-token",
    "safe request ID should round-trip",
  );
  expect(endpoint.requestCount === 0, "malformed tokens must not contact JWKS");
});

Deno.test("expired and tampered tokens are distinguished", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("failure-key");
  const endpoint = new JwksEndpoint([key.publicJwk]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds);

  const expired = await makeToken(key, nowSeconds, {
    issuedAt: nowSeconds - 7_200,
    notBefore: nowSeconds - 7_200,
    expiresAt: nowSeconds - 3_600,
  });
  await expectAuthFailure(authVerifier.verifyToken(expired), "token_expired", 401);

  const valid = await makeToken(key, nowSeconds);
  await expectAuthFailure(
    authVerifier.verifyToken(tamperSignature(valid)),
    "invalid_token",
    401,
  );
});

Deno.test("issuer audience time and UUID claims fail closed", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("claims-key");
  const endpoint = new JwksEndpoint([key.publicJwk]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds);

  const invalidTokens = await Promise.all([
    makeToken(key, nowSeconds, { tokenIssuer: "https://other.supabase.co/auth/v1" }),
    makeToken(key, nowSeconds, { tokenAudience: "other" }),
    makeToken(key, nowSeconds, { tokenUserID: "not-a-uuid" }),
    makeToken(key, nowSeconds, { tokenSessionID: "not-a-uuid" }),
    makeToken(key, nowSeconds, { issuedAt: nowSeconds + 120 }),
    makeToken(key, nowSeconds, { notBefore: nowSeconds + 120 }),
    makeToken(key, nowSeconds, { authenticatedAt: nowSeconds + 120 }),
  ]);

  for (const token of invalidTokens) {
    await expectAuthFailure(authVerifier.verifyToken(token), "invalid_token", 401);
  }
});

Deno.test("a valid non-user role returns forbidden instead of retrying login", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("role-key");
  const endpoint = new JwksEndpoint([key.publicJwk]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds);
  const token = await makeToken(key, nowSeconds, { role: "service_role" });

  await expectAuthFailure(authVerifier.verifyToken(token), "forbidden", 403);
});

Deno.test("algorithm confusion is rejected before contacting JWKS", async () => {
  const nowSeconds = Math.floor(Date.now() / 1_000);
  const key = await makeKey("asymmetric-key");
  const endpoint = new JwksEndpoint([key.publicJwk]);
  const authVerifier = verifier(endpoint, Date.now);
  const symmetricToken = await new SignJWT({
    role: "authenticated",
    session_id: sessionID,
  })
    .setProtectedHeader({ alg: "HS256", kid: "symmetric-key", typ: "JWT" })
    .setIssuer(issuer)
    .setAudience(audience)
    .setSubject(userID)
    .setIssuedAt(nowSeconds)
    .setExpirationTime(nowSeconds + 3_600)
    .sign(new TextEncoder().encode("not-a-production-secret-not-a-production-secret"));

  await expectAuthFailure(authVerifier.verifyToken(symmetricToken), "invalid_token", 401);
  expect(endpoint.requestCount === 0, "disallowed algorithms must not contact JWKS");
});

Deno.test("unknown kid refreshes once and then fails closed", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const currentKey = await makeKey("current-key");
  const unknownKey = await makeKey("unknown-key");
  const endpoint = new JwksEndpoint([currentKey.publicJwk]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds, {
    forcedRefreshCooldownMilliseconds: 60_000,
  });
  const token = await makeToken(unknownKey, nowSeconds);

  await expectAuthFailure(authVerifier.verifyToken(token), "invalid_token", 401);
  expect(endpoint.requestCount === 2, "unknown kid should cause one forced refresh");

  await expectAuthFailure(authVerifier.verifyToken(token), "invalid_token", 401);
  expect(endpoint.requestCount === 2, "refresh cooldown should throttle repeated unknown kids");
});

Deno.test("a failed unknown kid refresh does not activate the cooldown", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const oldKey = await makeKey("failed-refresh-old-key");
  const newKey = await makeKey("failed-refresh-new-key");
  const endpoint = new JwksEndpoint([oldKey.publicJwk]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds);
  await authVerifier.verifyToken(await makeToken(oldKey, nowSeconds));
  const newToken = await makeToken(newKey, nowSeconds);

  endpoint.unavailable = true;
  await expectAuthFailure(
    authVerifier.verifyToken(newToken),
    "auth_dependency_unavailable",
    503,
  );

  endpoint.unavailable = false;
  endpoint.keys = [oldKey.publicJwk, newKey.publicJwk];
  const principal = await authVerifier.verifyToken(newToken);
  expect(principal.userId === userID, "recovered JWKS should accept the rotated token immediately");
  expect(endpoint.requestCount === 3, "the recovery attempt must not be suppressed by cooldown");
});

Deno.test("old and new keys coexist during JWKS rotation", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const oldKey = await makeKey("old-key");
  const newKey = await makeKey("new-key");
  const endpoint = new JwksEndpoint([oldKey.publicJwk]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds);

  await authVerifier.verifyToken(await makeToken(oldKey, nowSeconds));
  endpoint.keys = [oldKey.publicJwk, newKey.publicJwk];
  await authVerifier.verifyToken(await makeToken(newKey, nowSeconds));
  await authVerifier.verifyToken(await makeToken(oldKey, nowSeconds));

  expect(endpoint.requestCount === 2, "new kid should refresh and retain both rotation keys");
});

Deno.test("concurrent unknown kid requests share the same rotation refresh", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const oldKey = await makeKey("concurrent-old-key");
  const newKey = await makeKey("concurrent-new-key");
  let requestCount = 0;
  let releaseRefresh: (() => void) | undefined;
  let markRefreshStarted: (() => void) | undefined;
  const refreshStarted = new Promise<void>((resolve) => {
    markRefreshStarted = resolve;
  });
  const fetcher = (): Promise<Response> => {
    requestCount += 1;
    if (requestCount === 1) {
      return Promise.resolve(new Response(JSON.stringify({ keys: [oldKey.publicJwk] })));
    }
    markRefreshStarted?.();
    return new Promise((resolve) => {
      releaseRefresh = () =>
        resolve(
          new Response(JSON.stringify({ keys: [oldKey.publicJwk, newKey.publicJwk] })),
        );
    });
  };
  const authVerifier = new AuthVerifier(testConfig(), {
    fetcher: fetcher as typeof fetch,
    now: () => nowMilliseconds,
  });
  await authVerifier.verifyToken(await makeToken(oldKey, nowSeconds));
  const newToken = await makeToken(newKey, nowSeconds);

  const first = authVerifier.verifyToken(newToken);
  await refreshStarted;
  const second = authVerifier.verifyToken(newToken);
  releaseRefresh?.();
  const principals = await Promise.all([first, second]);

  expect(principals.every((principal) => principal.userId === userID), "both requests should pass");
  expect(requestCount === 2, "concurrent requests should share one forced refresh");
});

Deno.test("known keys have a bounded stale window and unknown refresh failures return 503", async () => {
  let nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("stale-key");
  const endpoint = new JwksEndpoint([key.publicJwk]);
  endpoint.maxAgeSeconds = 1;
  const authVerifier = verifier(endpoint, () => nowMilliseconds, {
    staleWindowMilliseconds: 5_000,
  });
  const token = await makeToken(key, nowSeconds);

  await authVerifier.verifyToken(token);
  endpoint.unavailable = true;
  nowMilliseconds += 2_000;
  await authVerifier.verifyToken(token);
  expect(endpoint.requestCount === 2, "expired cache should attempt a refresh before stale use");

  nowMilliseconds += 6_000;
  await expectAuthFailure(
    authVerifier.verifyToken(token),
    "auth_dependency_unavailable",
    503,
  );
});

Deno.test("no-store and no-cache JWKS responses never use stale keys", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("revalidation-key");
  const token = await makeToken(key, nowSeconds);

  for (const directive of ["no-store", "no-cache"]) {
    const endpoint = new JwksEndpoint([key.publicJwk]);
    endpoint.cacheControl = directive;
    const authVerifier = verifier(endpoint, () => nowMilliseconds);
    await authVerifier.verifyToken(token);
    endpoint.unavailable = true;

    await expectAuthFailure(
      authVerifier.verifyToken(token),
      "auth_dependency_unavailable",
      503,
    );
    expect(endpoint.requestCount === 2, `${directive} must revalidate instead of using stale keys`);
  }
});

Deno.test("chunked JWKS responses are canceled at the byte limit", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("oversized-key");
  const token = await makeToken(key, nowSeconds);
  let canceled = false;
  let chunkCount = 0;
  const fetcher = (): Promise<Response> => {
    const body = new ReadableStream<Uint8Array>({
      pull(controller) {
        chunkCount += 1;
        controller.enqueue(new Uint8Array(40 * 1_024));
      },
      cancel() {
        canceled = true;
      },
    });
    return Promise.resolve(
      new Response(body, {
        headers: { "cache-control": "public, max-age=600" },
      }),
    );
  };
  const authVerifier = new AuthVerifier(testConfig(), {
    fetcher: fetcher as typeof fetch,
    now: () => nowMilliseconds,
  });

  await expectAuthFailure(
    authVerifier.verifyToken(token),
    "auth_dependency_unavailable",
    503,
  );
  expect(canceled, "oversized stream should be canceled");
  expect(chunkCount >= 2, "fixture should cross the 64 KiB boundary");
});

Deno.test("malformed and off-curve P-256 coordinates do not poison the cache", async () => {
  const nowMilliseconds = Date.UTC(2026, 6, 20, 5, 0, 0);
  const nowSeconds = Math.floor(nowMilliseconds / 1_000);
  const key = await makeKey("coordinate-key");
  const malformed = { ...key.publicJwk, x: "not-a-p256-coordinate" } as PublicJwk;
  const offCurve = {
    ...key.publicJwk,
    x: "A".repeat(43),
    y: "A".repeat(43),
  } as PublicJwk;
  const endpoint = new JwksEndpoint([malformed]);
  const authVerifier = verifier(endpoint, () => nowMilliseconds);
  const token = await makeToken(key, nowSeconds);

  await expectAuthFailure(
    authVerifier.verifyToken(token),
    "auth_dependency_unavailable",
    503,
  );
  endpoint.keys = [offCurve];
  await expectAuthFailure(
    authVerifier.verifyToken(token),
    "auth_dependency_unavailable",
    503,
  );
  endpoint.keys = [key.publicJwk];
  const principal = await authVerifier.verifyToken(token);

  expect(principal.userId === userID, "a corrected JWKS should be fetched and accepted");
  expect(endpoint.requestCount === 3, "invalid JWKS must not remain cached");
});

Deno.test("stable 429 and 503 envelopes expose no provider details", async () => {
  const limited = lensAPIErrorResponse("rate_limited", "request-rate-limit", 42);
  expect(limited.status === 429, "rate limit should return 429");
  expect(limited.headers.get("retry-after") === "42", "retry delay should be explicit");
  const limitedBody = await limited.json();
  expect(limitedBody.code === "rate_limited", "rate limit code should be stable");

  const unavailable = lensAPIErrorResponse(
    "auth_dependency_unavailable",
    "request-auth-dependency",
  );
  expect(unavailable.status === 503, "dependency failure should return 503");
  const unavailableBody = await unavailable.text();
  expect(!unavailableBody.includes("supabase"), "provider details must not leak");
  expect(!unavailableBody.includes("token"), "credentials must not leak");
});
