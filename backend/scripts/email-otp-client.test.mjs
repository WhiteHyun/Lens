import assert from "node:assert/strict";
import test from "node:test";
import {
  AuthSmokeError,
  readAuthSmokeConfig,
  requestEmailOtp,
  verifyEmailOtp,
} from "./email-otp-client.mjs";

const config = {
  baseUrl: "https://project.supabase.co",
  publishableKey: "sb_publishable_test_value",
  email: "developer@example.com",
};

function jwt(payload) {
  return [
    Buffer.from(JSON.stringify({ alg: "ES256", kid: "test-key", typ: "JWT" })).toString("base64url"),
    Buffer.from(JSON.stringify(payload)).toString("base64url"),
    "test-signature",
  ].join(".");
}

test("configuration permits HTTPS and loopback HTTP only", () => {
  assert.equal(
    readAuthSmokeConfig({
      SUPABASE_URL: "http://127.0.0.1:54321",
      SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test_value",
      LENS_AUTH_TEST_EMAIL: "Developer@Example.com",
    }).email,
    "developer@example.com",
  );
  assert.throws(
    () =>
      readAuthSmokeConfig({
        SUPABASE_URL: "http://example.com",
        SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test_value",
        LENS_AUTH_TEST_EMAIL: "developer@example.com",
      }),
    (error) => error instanceof AuthSmokeError && error.code === "insecure_supabase_url",
  );
});

test("request sends only the OTP request contract", async () => {
  let captured;
  const result = await requestEmailOtp(config, async (url, options) => {
    captured = { url, options };
    return new Response("{}", { status: 200, headers: { "content-type": "application/json" } });
  });

  assert.deepEqual(result, { status: "otp_requested" });
  assert.equal(captured.url, "https://project.supabase.co/auth/v1/otp");
  assert.equal(captured.options.headers.apikey, config.publishableKey);
  assert.deepEqual(JSON.parse(captured.options.body), { email: config.email, create_user: true });
});

test("verify validates the session claim contract without returning tokens", async () => {
  const subject = "1a5e986e-3ca9-4f32-9324-abc0598c701d";
  const sessionId = "65f4dff0-8b29-4cd5-a6f8-df4fb8e1b2d5";
  const now = Date.parse("2026-07-17T00:00:00Z");
  const accessToken = jwt({
    iss: "https://project.supabase.co/auth/v1",
    aud: "authenticated",
    role: "authenticated",
    sub: subject,
    session_id: sessionId,
    exp: Math.floor(now / 1000) + 3600,
  });

  const requests = [];
  const result = await verifyEmailOtp(
    config,
    "123456",
    async (url) => {
      requests.push(url);
      if (url.endsWith("/.well-known/jwks.json")) {
        return new Response(
          JSON.stringify({
            keys: [{ kid: "test-key", kty: "EC", crv: "P-256", alg: "ES256", key_ops: ["verify"] }],
          }),
          { status: 200, headers: { "content-type": "application/json" } },
        );
      }
      return new Response(
        JSON.stringify({
          access_token: accessToken,
          refresh_token: "refresh-secret",
          user: { id: subject },
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      );
    },
    now,
  );

  assert.equal(result.status, "session_verified");
  assert.equal(result.subject, subject);
  assert.equal(result.sessionId, sessionId);
  assert.equal(result.issuer, "https://project.supabase.co/auth/v1");
  assert.equal(result.algorithm, "ES256");
  assert.equal(result.keyType, "EC");
  assert.equal(result.curve, "P-256");
  assert.deepEqual(requests, [
    "https://project.supabase.co/auth/v1/verify",
    "https://project.supabase.co/auth/v1/.well-known/jwks.json",
  ]);
  assert.equal("accessToken" in result, false);
  assert.equal("refreshToken" in result, false);
});

test("verify rejects malformed codes before making a request", async () => {
  let called = false;
  await assert.rejects(
    verifyEmailOtp(config, "12345x", async () => {
      called = true;
      return new Response();
    }),
    (error) => error instanceof AuthSmokeError && error.code === "invalid_otp_format",
  );
  assert.equal(called, false);
});

test("API failures expose stable codes without provider messages", async () => {
  await assert.rejects(
    requestEmailOtp(
      config,
      async () =>
        new Response(JSON.stringify({ error_code: "over_email_send_rate_limit", msg: "PII" }), {
          status: 429,
          headers: { "content-type": "application/json" },
        }),
    ),
    (error) =>
      error instanceof AuthSmokeError &&
      error.code === "over_email_send_rate_limit" &&
      error.status === 429 &&
      !error.message.includes("PII"),
  );
});
