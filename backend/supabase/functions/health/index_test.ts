import {
  type EnvironmentReader,
  handleHealth,
  readRuntimeConfig,
  RuntimeConfigurationError,
} from "./index.ts";

function environment(values: Record<string, string> = {}): EnvironmentReader {
  return { get: (name) => values[name] };
}

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

Deno.test("health returns only safe runtime metadata", async () => {
  const response = handleHealth(
    new Request("http://localhost/health", { headers: { "x-request-id": "request-123" } }),
    environment({ LENS_ENVIRONMENT: "development", LENS_API_VERSION: "v1" }),
  );

  expect(response.status === 200, "expected a successful health response");
  expect(response.headers.get("cache-control") === "no-store", "health must not be cached");
  expect(response.headers.get("x-request-id") === "request-123", "request ID should round-trip");
  const body = await response.json();
  expect(body.status === "ok", "expected ok status");
  expect(body.service === "lens-api", "expected service name");
  expect(body.environment === "development", "expected safe environment metadata");
  expect(body.apiVersion === "v1", "expected API version");
  expect(!("supabaseUrl" in body), "health must not expose project configuration");
});

Deno.test("health returns no body for HEAD", async () => {
  const response = handleHealth(
    new Request("http://localhost/health", { method: "HEAD" }),
    environment({ LENS_ENVIRONMENT: "local", LENS_API_VERSION: "v1" }),
  );

  expect(response.status === 200, "expected a successful HEAD response");
  expect((await response.text()) === "", "HEAD must not include a body");
});

Deno.test("health rejects unsupported methods", () => {
  const response = handleHealth(
    new Request("http://localhost/health", { method: "POST" }),
    environment({ LENS_ENVIRONMENT: "local", LENS_API_VERSION: "v1" }),
  );

  expect(response.status === 405, "expected method not allowed");
  expect(response.headers.get("allow") === "GET, HEAD", "expected allow header");
});

Deno.test("health fails closed when runtime configuration is missing", async () => {
  const response = handleHealth(new Request("http://localhost/health"), environment());

  expect(response.status === 503, "expected configuration failure");
  const body = await response.json();
  expect(body.code === "configuration_error", "expected stable error code");
});

Deno.test("runtime configuration accepts only explicit values", () => {
  let thrown: unknown;
  try {
    readRuntimeConfig(environment({ LENS_ENVIRONMENT: "staging", LENS_API_VERSION: "v2" }));
  } catch (error) {
    thrown = error;
  }
  expect(thrown instanceof RuntimeConfigurationError, "unexpected values must fail closed");
});
