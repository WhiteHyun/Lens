import {
  type GatewayEnvironment,
  type GatewayFetcher,
  handleGateway,
  readGatewayConfiguration,
} from "./index.ts";

const validEnvironment: GatewayEnvironment = {
  LENS_SUPABASE_ORIGIN: "https://project-ref.supabase.co",
  LENS_SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test",
};

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function recorder(response: Response = Response.json({ ok: true })) {
  const requests: Request[] = [];
  const fetcher: GatewayFetcher = (request) => {
    requests.push(request);
    return Promise.resolve(response);
  };
  return { requests, fetcher };
}

Deno.test("gateway rewrites account routes and forwards only contracted headers", async () => {
  const upstream = recorder(
    new Response(JSON.stringify({ account: { id: "account-id", state: "active" } }), {
      headers: {
        "content-type": "application/json",
        "set-cookie": "session=secret",
        "x-upstream-internal": "hidden",
      },
    }),
  );
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: {
        accept: "application/json",
        authorization: "Bearer user-token",
        apikey: "attacker-key",
        cookie: "session=private",
        "content-type": "application/json; charset=utf-8",
        "x-lens-app-version": "1.0.0",
        "x-lens-installation-id": "install-123",
        "x-lens-installation-secret": "installation-secret",
        "x-request-id": "request-123",
      },
      body: JSON.stringify({ instanceName: "Mac" }),
    }),
    validEnvironment,
    upstream.fetcher,
  );

  expect(response.status === 200, "expected successful proxy response");
  expect(response.headers.get("cache-control") === "no-store", "responses must not be cached");
  expect(response.headers.get("x-request-id") === "request-123", "request ID should round-trip");
  expect(response.headers.get("set-cookie") === null, "cookies must not cross the gateway");
  expect(response.headers.get("x-upstream-internal") === null, "internal headers must be removed");

  const request = upstream.requests[0];
  expect(
    request.url === "https://project-ref.supabase.co/functions/v1/account-bootstrap",
    "route rewrite failed",
  );
  expect(
    request.headers.get("authorization") === "Bearer user-token",
    "authorization should be forwarded",
  );
  expect(
    request.headers.get("apikey") === "sb_publishable_test",
    "gateway key must replace client input",
  );
  expect(request.headers.get("cookie") === null, "cookies must not reach Supabase");
  expect(
    request.headers.get("x-lens-installation-secret") === "installation-secret",
    "secret should be forwarded",
  );
  expect(
    await request.text() === JSON.stringify({ instanceName: "Mac" }),
    "body should be forwarded",
  );
});

Deno.test("public routes do not forward credentials they do not need", async () => {
  const upstream = recorder();
  await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health", {
      headers: {
        authorization: "Bearer private",
        cookie: "session=private",
        "x-lens-installation-secret": "installation-secret",
      },
    }),
    validEnvironment,
    upstream.fetcher,
  );

  const request = upstream.requests[0];
  expect(
    request.url === "https://project-ref.supabase.co/functions/v1/health",
    "health route rewrite failed",
  );
  expect(request.headers.get("authorization") === null, "health must not forward authorization");
  expect(request.headers.get("cookie") === null, "health must not forward cookies");
  expect(
    request.headers.get("x-lens-installation-secret") === null,
    "health must not forward installation secrets",
  );
});

Deno.test("unknown routes fail closed without contacting the origin", async () => {
  const upstream = recorder();
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/admin/users"),
    validEnvironment,
    upstream.fetcher,
  );

  expect(response.status === 404, "unknown routes should return 404");
  expect((await response.json()).code === "route_not_found", "expected stable route error");
  expect(upstream.requests.length === 0, "unknown routes must not reach the origin");
});

Deno.test("known routes reject unsupported methods with an Allow header", async () => {
  const upstream = recorder();
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap"),
    validEnvironment,
    upstream.fetcher,
  );

  expect(response.status === 405, "wrong methods should return 405");
  expect(response.headers.get("allow") === "POST", "expected route Allow header");
  expect(upstream.requests.length === 0, "wrong methods must not reach the origin");
});

Deno.test("contracted routes reject query parameters", async () => {
  const upstream = recorder();
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health?debug=true"),
    validEnvironment,
    upstream.fetcher,
  );

  expect(response.status === 400, "query parameters should be rejected");
  expect((await response.json()).code === "invalid_request", "expected stable query error");
  expect(upstream.requests.length === 0, "queries must not reach the origin");
});

Deno.test("POST routes require JSON", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "text/plain" },
      body: "instance",
    }),
    validEnvironment,
    recorder().fetcher,
  );

  expect(response.status === 415, "non-JSON bodies should be rejected");
  expect((await response.json()).code === "unsupported_media_type", "expected stable media error");
});

Deno.test("body limits cover requests without a trusted content length", async () => {
  const upstream = recorder();
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ instanceName: "x".repeat(2048) }),
    }),
    { ...validEnvironment, LENS_GATEWAY_MAX_BODY_BYTES: "1024" },
    upstream.fetcher,
  );

  expect(response.status === 413, "oversized bodies should be rejected");
  expect((await response.json()).code === "request_too_large", "expected stable size error");
  expect(upstream.requests.length === 0, "oversized bodies must not reach the origin");
});

Deno.test("request body reads have a bounded deadline", async () => {
  let canceled = false;
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(new TextEncoder().encode("{"));
    },
    cancel() {
      canceled = true;
    },
  });
  const upstream = recorder();
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: stream,
    }),
    { ...validEnvironment, LENS_GATEWAY_REQUEST_BODY_TIMEOUT_MS: "100" },
    upstream.fetcher,
  );

  expect(response.status === 408, "stalled request bodies should return 408");
  expect((await response.json()).code === "request_timeout", "expected stable request timeout");
  expect(canceled, "timed out request streams should be canceled");
  expect(upstream.requests.length === 0, "incomplete request bodies must not reach the origin");
});

Deno.test("invalid request IDs are replaced", async () => {
  const upstream = recorder();
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health", {
      headers: { "x-request-id": "private value with spaces" },
    }),
    validEnvironment,
    upstream.fetcher,
  );

  const id = response.headers.get("x-request-id");
  expect(id !== null && /^[0-9a-f-]{36}$/.test(id), "expected a generated UUID");
  expect(
    upstream.requests[0].headers.get("x-request-id") === id,
    "generated ID should reach the origin",
  );
});

Deno.test("upstream 5xx responses are replaced without leaking provider details", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health"),
    validEnvironment,
    recorder(new Response("database password leaked", { status: 503 })).fetcher,
  );

  expect(response.status === 502, "upstream failures should return 502");
  const body = await response.json();
  expect(body.code === "upstream_unavailable", "expected stable upstream error");
  expect(!JSON.stringify(body).includes("password"), "provider details must not leak");
});

Deno.test("upstream redirects are replaced without leaking provider locations", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health"),
    validEnvironment,
    recorder(
      new Response("redirect", {
        status: 302,
        headers: { location: "https://provider.internal/private" },
      }),
    ).fetcher,
  );

  expect(response.status === 502, "upstream redirects should return 502");
  expect(response.headers.get("location") === null, "provider locations must not leak");
  expect((await response.json()).code === "upstream_unavailable", "expected stable redirect error");
});

Deno.test("non-Lens upstream 4xx responses are replaced", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "application/json", "x-request-id": "request-platform-error" },
      body: "{}",
    }),
    validEnvironment,
    recorder(
      new Response('{"msg":"Invalid API key: provider-secret"}', {
        status: 401,
        headers: { "content-type": "application/json" },
      }),
    ).fetcher,
  );

  expect(response.status === 502, "platform 4xx responses should return 502");
  const body = await response.json();
  expect(body.code === "invalid_upstream_response", "expected stable platform error");
  expect(!JSON.stringify(body).includes("provider-secret"), "provider details must not leak");
});

Deno.test("conforming Lens 4xx responses preserve the application contract", async () => {
  const id = "request-lens-error";
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "application/json", "x-request-id": id },
      body: "{}",
    }),
    validEnvironment,
    recorder(Response.json(
      { code: "invalid_token", message: "The authentication token is invalid.", requestId: id },
      { status: 401, headers: { "x-request-id": id } },
    )).fetcher,
  );

  expect(response.status === 401, "Lens application errors should preserve their status");
  expect((await response.json()).code === "invalid_token", "expected Lens error body");
});

Deno.test("conforming Lens 4xx responses are rebuilt from validated fields", async () => {
  const id = "request-duplicate-error-field";
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "application/json", "x-request-id": id },
      body: "{}",
    }),
    validEnvironment,
    recorder(
      new Response(
        `{"code":"invalid_token","message":"provider-secret","message":"The authentication token is invalid.","requestId":"${id}"}`,
        {
          status: 401,
          headers: { "content-type": "application/json", "x-request-id": id },
        },
      ),
    ).fetcher,
  );

  expect(response.status === 401, "validated Lens application errors should preserve status");
  const body = await response.text();
  expect(
    body === JSON.stringify({
      code: "invalid_token",
      message: "The authentication token is invalid.",
      requestId: id,
    }),
    "the gateway should emit a canonical error envelope",
  );
  expect(
    !body.includes("provider-secret"),
    "discarded duplicate fields must not cross the gateway",
  );
});

Deno.test("Lens-like provider errors must match code, status, and message contracts", async () => {
  const id = "request-provider-envelope";
  for (
    const [status, code, message] of [
      [401, "provider_error", "Invalid API key: provider-secret"],
      [401, "invalid_token", "Invalid API key: provider-secret"],
      [403, "invalid_token", "The authentication token is invalid."],
    ] as const
  ) {
    const response = await handleGateway(
      new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
        method: "POST",
        headers: { "content-type": "application/json", "x-request-id": id },
        body: "{}",
      }),
      validEnvironment,
      recorder(Response.json(
        { code, message, requestId: id },
        {
          status,
          headers: { "retry-after": "provider-secret", "x-request-id": id },
        },
      )).fetcher,
    );

    expect(response.status === 502, "unknown error contracts should fail closed");
    const body = await response.text();
    expect(body.includes("invalid_upstream_response"), "expected stable gateway error");
    expect(!body.includes("provider-secret"), "provider details must not cross the gateway");
    expect(
      response.headers.get("retry-after") === null,
      "provider headers must not cross the gateway",
    );
  }
});

Deno.test("upstream response bodies are bounded", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health"),
    { ...validEnvironment, LENS_GATEWAY_MAX_RESPONSE_BYTES: "1024" },
    recorder(new Response("x".repeat(2048))).fetcher,
  );

  expect(response.status === 502, "oversized upstream bodies should return 502");
  expect(
    (await response.json()).code === "invalid_upstream_response",
    "expected stable upstream body error",
  );
});

Deno.test("network failures return a stable unavailable error", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health"),
    validEnvironment,
    () => Promise.reject(new Error("private provider failure")),
  );

  expect(response.status === 502, "network failures should return 502");
  expect((await response.json()).code === "upstream_unavailable", "expected stable network error");
});

Deno.test("upstream requests have a bounded timeout", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health"),
    { ...validEnvironment, LENS_GATEWAY_REQUEST_TIMEOUT_MS: "100" },
    (request) =>
      new Promise((_resolve, reject) => {
        request.signal.addEventListener("abort", () =>
          reject(new DOMException("Aborted", "AbortError")));
      }),
  );

  expect(response.status === 504, "timed out requests should return 504");
  expect((await response.json()).code === "upstream_timeout", "expected stable timeout error");
});

Deno.test("upstream response body reads share the bounded timeout", async () => {
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/health"),
    { ...validEnvironment, LENS_GATEWAY_REQUEST_TIMEOUT_MS: "100" },
    (request) =>
      Promise.resolve(
        new Response(
          new ReadableStream({
            start(controller) {
              request.signal.addEventListener("abort", () =>
                controller.error(new DOMException("Aborted", "AbortError")));
            },
          }),
        ),
      ),
  );

  expect(response.status === 504, "stalled upstream bodies should return 504");
  expect((await response.json()).code === "upstream_timeout", "expected stable body timeout error");
});

Deno.test("request body time counts against the end-to-end gateway deadline", async () => {
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      setTimeout(() => {
        controller.enqueue(new TextEncoder().encode("{}"));
        controller.close();
      }, 100);
    },
  });
  let upstreamStartedAt = 0;
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: stream,
    }),
    {
      ...validEnvironment,
      LENS_GATEWAY_REQUEST_BODY_TIMEOUT_MS: "1000",
      LENS_GATEWAY_REQUEST_TIMEOUT_MS: "200",
    },
    (request) => {
      upstreamStartedAt = performance.now();
      return new Promise((_resolve, reject) => {
        request.signal.addEventListener(
          "abort",
          () => reject(new DOMException("Aborted", "AbortError")),
        );
      });
    },
  );

  expect(response.status === 504, "the composed request should reach its gateway deadline");
  expect((await response.json()).code === "upstream_timeout", "expected stable timeout error");
  expect(
    performance.now() - upstreamStartedAt < 160,
    "body upload time must reduce the remaining upstream budget",
  );
});

Deno.test("the end-to-end gateway deadline also interrupts a stalled request body", async () => {
  let canceled = false;
  const stream = new ReadableStream<Uint8Array>({
    cancel() {
      canceled = true;
    },
  });
  const startedAt = performance.now();
  const upstream = recorder();
  const response = await handleGateway(
    new Request("https://api.lens.whitehyun.com/v1/account/bootstrap", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: stream,
    }),
    {
      ...validEnvironment,
      LENS_GATEWAY_REQUEST_BODY_TIMEOUT_MS: "1000",
      LENS_GATEWAY_REQUEST_TIMEOUT_MS: "100",
    },
    upstream.fetcher,
  );

  expect(response.status === 504, "the end-to-end deadline should win during body upload");
  expect((await response.json()).code === "upstream_timeout", "expected stable timeout error");
  expect(
    performance.now() - startedAt < 300,
    "the body timeout must not extend the request budget",
  );
  expect(canceled, "the stalled request body should be canceled");
  expect(upstream.requests.length === 0, "a timed-out body must not reach the origin");
});

Deno.test("configuration rejects non-Supabase origins and non-publishable keys", () => {
  for (
    const environment of [
      { ...validEnvironment, LENS_SUPABASE_ORIGIN: "https://example.com" },
      { ...validEnvironment, LENS_SUPABASE_ORIGIN: "https://project-ref.supabase.co/path" },
      { ...validEnvironment, LENS_SUPABASE_PUBLISHABLE_KEY: "sb_secret_private" },
      { ...validEnvironment, LENS_SUPABASE_PUBLISHABLE_KEY: "sb_publishable_invalid value" },
      { ...validEnvironment, LENS_GATEWAY_REQUEST_TIMEOUT_MS: "90000" },
    ]
  ) {
    let failure: unknown;
    try {
      readGatewayConfiguration(environment);
    } catch (error) {
      failure = error;
    }
    expect(failure instanceof Error, "invalid gateway configuration must fail closed");
  }
});

Deno.test("configuration leaves room for valid mutation operations", () => {
  const configuration = readGatewayConfiguration(validEnvironment);
  expect(
    configuration.requestTimeoutCapMilliseconds === 85_000,
    "the end-to-end gateway cap should remain below the 90-second client deadline",
  );
  expect(
    configuration.requestBodyTimeoutMilliseconds === 10_000,
    "request body reads should have an independent deadline",
  );
});

Deno.test("insecure public requests are rejected except for local development", async () => {
  const upstream = recorder();
  const response = await handleGateway(
    new Request("http://api.lens.whitehyun.com/v1/health"),
    validEnvironment,
    upstream.fetcher,
  );
  expect(response.status === 400, "public HTTP should be rejected");
  expect((await response.json()).code === "https_required", "expected HTTPS error");

  const local = await handleGateway(
    new Request("http://127.0.0.1/v1/health"),
    {
      LENS_SUPABASE_ORIGIN: "http://127.0.0.1:54321",
      LENS_SUPABASE_PUBLISHABLE_KEY: "sb_publishable_local",
    },
    upstream.fetcher,
  );
  expect(local.status === 200, "loopback HTTP should support local development");
});
