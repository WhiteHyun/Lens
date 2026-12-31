const allowedEnvironments = new Set(["local", "development", "production"]);
const allowedApiVersions = new Set(["v1"]);

export interface EnvironmentReader {
  get(name: string): string | undefined;
}

export interface LensRuntimeConfig {
  environment: string;
  apiVersion: string;
}

export class RuntimeConfigurationError extends Error {
  constructor() {
    super("Lens API runtime configuration is invalid.");
    this.name = "RuntimeConfigurationError";
  }
}

export function readRuntimeConfig(environment: EnvironmentReader): LensRuntimeConfig {
  const lensEnvironment = environment.get("LENS_ENVIRONMENT")?.trim();
  const apiVersion = environment.get("LENS_API_VERSION")?.trim();

  if (
    !lensEnvironment ||
    !allowedEnvironments.has(lensEnvironment) ||
    !apiVersion ||
    !allowedApiVersions.has(apiVersion)
  ) {
    throw new RuntimeConfigurationError();
  }

  return { environment: lensEnvironment, apiVersion };
}

function requestID(request: Request): string {
  const supplied = request.headers.get("x-request-id")?.trim();
  if (supplied && supplied.length <= 128 && /^[A-Za-z0-9._:-]+$/.test(supplied)) {
    return supplied;
  }
  return crypto.randomUUID();
}

function jsonResponse(
  body: Record<string, string>,
  status: number,
  requestId: string,
  method: string,
  extraHeaders: HeadersInit = {},
): Response {
  const headers = new Headers(extraHeaders);
  headers.set("cache-control", "no-store");
  headers.set("content-type", "application/json; charset=utf-8");
  headers.set("x-request-id", requestId);

  return new Response(method === "HEAD" ? null : JSON.stringify(body), { status, headers });
}

export function handleHealth(
  request: Request,
  environment: EnvironmentReader = Deno.env,
): Response {
  const id = requestID(request);

  if (request.method !== "GET" && request.method !== "HEAD") {
    return jsonResponse(
      { code: "method_not_allowed", message: "Only GET and HEAD are supported." },
      405,
      id,
      request.method,
      { allow: "GET, HEAD" },
    );
  }

  try {
    const config = readRuntimeConfig(environment);
    return jsonResponse(
      {
        status: "ok",
        service: "lens-api",
        environment: config.environment,
        apiVersion: config.apiVersion,
      },
      200,
      id,
      request.method,
    );
  } catch (error) {
    if (!(error instanceof RuntimeConfigurationError)) {
      throw error;
    }
    return jsonResponse(
      { code: "configuration_error", message: "The service is not configured." },
      503,
      id,
      request.method,
    );
  }
}

if (import.meta.main) {
  Deno.serve((request) => handleHealth(request));
}
