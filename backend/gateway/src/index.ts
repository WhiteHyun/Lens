const requestIDPattern = /^[A-Za-z0-9._:-]+$/;
const publishableKeyPattern = /^sb_publishable_[A-Za-z0-9_-]{1,512}$/;
const lensErrorCodePattern = /^[a-z][a-z0-9_]{0,63}$/;
const defaultMaximumBodyBytes = 64 * 1024;
const defaultMaximumResponseBytes = 256 * 1024;
const defaultRequestBodyTimeoutMilliseconds = 10_000;
const defaultRequestTimeoutCapMilliseconds = 85_000;

interface LensErrorContract {
  readonly code: string;
  readonly message: string;
  readonly status: number;
}

const lensErrorContracts: readonly LensErrorContract[] = Object.freeze([
  { code: "missing_token", message: "Authentication is required.", status: 401 },
  { code: "invalid_token", message: "The authentication token is invalid.", status: 401 },
  { code: "token_expired", message: "The authentication token has expired.", status: 401 },
  {
    code: "session_revoked",
    message: "The authentication session is no longer valid.",
    status: 401,
  },
  {
    code: "reauthentication_required",
    message: "Sign in again before performing this action.",
    status: 401,
  },
  { code: "account_suspended", message: "The account is suspended.", status: 403 },
  { code: "forbidden", message: "The request is not permitted.", status: 403 },
  { code: "installation_invalid", message: "The installation credential is invalid.", status: 403 },
  { code: "account_inactive", message: "The account is not active.", status: 403 },
  { code: "invalid_request", message: "The request is invalid.", status: 400 },
  {
    code: "identity_conflict",
    message: "The identity conflicts with an existing account.",
    status: 409,
  },
  {
    code: "identity_conflict",
    message: "The resource is already linked to another account.",
    status: 409,
  },
  { code: "rate_limited", message: "Too many requests were made.", status: 429 },
]);

interface GatewayRoute {
  readonly methods: readonly string[];
  readonly upstreamPath: string;
  readonly requestTimeoutMilliseconds: number;
  readonly forwardsAuthorization: boolean;
  readonly forwardsInstallationMetadata: boolean;
  readonly forwardsInstallationSecret: boolean;
}

const routes = new Map<string, GatewayRoute>([
  [
    "/v1/health",
    {
      methods: ["GET", "HEAD"],
      upstreamPath: "/functions/v1/health",
      requestTimeoutMilliseconds: 10_000,
      forwardsAuthorization: false,
      forwardsInstallationMetadata: false,
      forwardsInstallationSecret: false,
    },
  ],
  [
    "/v1/account/bootstrap",
    {
      methods: ["POST"],
      upstreamPath: "/functions/v1/account-bootstrap",
      requestTimeoutMilliseconds: 30_000,
      forwardsAuthorization: true,
      forwardsInstallationMetadata: true,
      forwardsInstallationSecret: true,
    },
  ],
  [
    "/v1/account/delete",
    {
      methods: ["POST"],
      upstreamPath: "/functions/v1/account-delete",
      requestTimeoutMilliseconds: 60_000,
      forwardsAuthorization: true,
      forwardsInstallationMetadata: true,
      forwardsInstallationSecret: true,
    },
  ],
]);

export interface GatewayEnvironment {
  readonly LENS_SUPABASE_ORIGIN?: string;
  readonly LENS_SUPABASE_PUBLISHABLE_KEY?: string;
  readonly LENS_GATEWAY_MAX_BODY_BYTES?: string;
  readonly LENS_GATEWAY_MAX_RESPONSE_BYTES?: string;
  readonly LENS_GATEWAY_REQUEST_BODY_TIMEOUT_MS?: string;
  readonly LENS_GATEWAY_REQUEST_TIMEOUT_MS?: string;
}

interface GatewayConfiguration {
  readonly upstreamOrigin: URL;
  readonly publishableKey: string;
  readonly maximumBodyBytes: number;
  readonly maximumResponseBytes: number;
  readonly requestBodyTimeoutMilliseconds: number;
  readonly requestTimeoutCapMilliseconds: number;
}

export type GatewayFetcher = (request: Request) => Promise<Response>;

class GatewayFailure extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    readonly publicMessage: string,
  ) {
    super(code);
    this.name = "GatewayFailure";
  }
}

class GatewayConfigurationFailure extends GatewayFailure {
  constructor() {
    super(503, "configuration_error", "The Lens API gateway is not configured.");
    this.name = "GatewayConfigurationFailure";
  }
}

function integerConfiguration(
  value: string | undefined,
  fallback: number,
  minimum: number,
  maximum: number,
): number {
  if (value === undefined) return fallback;
  if (!/^\d+$/.test(value)) throw new GatewayConfigurationFailure();
  const parsed = Number(value);
  if (!Number.isSafeInteger(parsed) || parsed < minimum || parsed > maximum) {
    throw new GatewayConfigurationFailure();
  }
  return parsed;
}

function isLoopback(hostname: string): boolean {
  return hostname === "localhost" || hostname === "127.0.0.1" || hostname === "[::1]";
}

export function readGatewayConfiguration(environment: GatewayEnvironment): GatewayConfiguration {
  const rawOrigin = environment.LENS_SUPABASE_ORIGIN?.trim();
  const publishableKey = environment.LENS_SUPABASE_PUBLISHABLE_KEY?.trim();
  if (!rawOrigin || !publishableKey || !publishableKeyPattern.test(publishableKey)) {
    throw new GatewayConfigurationFailure();
  }

  let upstreamOrigin: URL;
  try {
    upstreamOrigin = new URL(rawOrigin);
  } catch {
    throw new GatewayConfigurationFailure();
  }
  const isHostedSupabase = upstreamOrigin.protocol === "https:" &&
    /^[a-z0-9-]+\.supabase\.co$/.test(upstreamOrigin.hostname);
  const isLocalSupabase = upstreamOrigin.protocol === "http:" &&
    isLoopback(upstreamOrigin.hostname);
  if (
    (!isHostedSupabase && !isLocalSupabase) ||
    upstreamOrigin.username !== "" ||
    upstreamOrigin.password !== "" ||
    upstreamOrigin.pathname !== "/" ||
    upstreamOrigin.search !== "" ||
    upstreamOrigin.hash !== ""
  ) {
    throw new GatewayConfigurationFailure();
  }

  return Object.freeze({
    upstreamOrigin,
    publishableKey,
    maximumBodyBytes: integerConfiguration(
      environment.LENS_GATEWAY_MAX_BODY_BYTES,
      defaultMaximumBodyBytes,
      1024,
      1024 * 1024,
    ),
    maximumResponseBytes: integerConfiguration(
      environment.LENS_GATEWAY_MAX_RESPONSE_BYTES,
      defaultMaximumResponseBytes,
      1024,
      4 * 1024 * 1024,
    ),
    requestBodyTimeoutMilliseconds: integerConfiguration(
      environment.LENS_GATEWAY_REQUEST_BODY_TIMEOUT_MS,
      defaultRequestBodyTimeoutMilliseconds,
      100,
      30_000,
    ),
    requestTimeoutCapMilliseconds: integerConfiguration(
      environment.LENS_GATEWAY_REQUEST_TIMEOUT_MS,
      defaultRequestTimeoutCapMilliseconds,
      100,
      85_000,
    ),
  });
}

function requestID(request: Request): string {
  const supplied = request.headers.get("x-request-id")?.trim();
  if (supplied && supplied.length <= 128 && requestIDPattern.test(supplied)) {
    return supplied;
  }
  return crypto.randomUUID();
}

function jsonError(
  failure: GatewayFailure,
  id: string,
  method: string,
  headers?: HeadersInit,
): Response {
  const responseHeaders = new Headers(headers);
  responseHeaders.set("cache-control", "no-store");
  responseHeaders.set("content-type", "application/json; charset=utf-8");
  responseHeaders.set("x-request-id", id);
  const body = method === "HEAD"
    ? null
    : JSON.stringify({ code: failure.code, message: failure.publicMessage, requestId: id });
  return new Response(body, { status: failure.status, headers: responseHeaders });
}

function requireHTTPS(url: URL): void {
  if (url.protocol === "https:" || (url.protocol === "http:" && isLoopback(url.hostname))) return;
  throw new GatewayFailure(400, "https_required", "Lens API requests require HTTPS.");
}

function requireJSON(request: Request): void {
  const mediaType = request.headers.get("content-type")?.split(";", 1)[0]?.trim().toLowerCase();
  if (mediaType !== "application/json") {
    throw new GatewayFailure(
      415,
      "unsupported_media_type",
      "This endpoint requires application/json.",
    );
  }
}

async function boundedBody(
  request: Request,
  maximumBytes: number,
  timeoutMilliseconds: number,
  timeoutFailure: GatewayFailure,
): Promise<Uint8Array<ArrayBuffer> | undefined> {
  if (request.body === null) return undefined;
  const contentLength = request.headers.get("content-length");
  if (contentLength !== null) {
    if (!/^\d+$/.test(contentLength)) {
      throw new GatewayFailure(400, "invalid_request", "The request is malformed.");
    }
    if (Number(contentLength) > maximumBytes) {
      throw new GatewayFailure(413, "request_too_large", "The request body is too large.");
    }
  }

  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let receivedBytes = 0;
  let timeout: number | undefined;
  const deadline = new Promise<never>((_resolve, reject) => {
    timeout = setTimeout(
      () => reject(timeoutFailure),
      timeoutMilliseconds,
    );
  });
  try {
    while (true) {
      const result = await Promise.race([reader.read(), deadline]);
      if (result.done) break;
      receivedBytes += result.value.byteLength;
      if (receivedBytes > maximumBytes) {
        await reader.cancel();
        throw new GatewayFailure(413, "request_too_large", "The request body is too large.");
      }
      chunks.push(result.value);
    }
  } catch (error) {
    await reader.cancel(error).catch(() => undefined);
    throw error;
  } finally {
    clearTimeout(timeout);
  }

  const body = new Uint8Array(receivedBytes);
  let offset = 0;
  for (const chunk of chunks) {
    body.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return body;
}

async function boundedResponseBody(
  response: Response,
  maximumBytes: number,
): Promise<Uint8Array<ArrayBuffer> | null> {
  if (response.body === null) return null;
  const contentLength = response.headers.get("content-length");
  if (
    contentLength !== null &&
    (!/^\d+$/.test(contentLength) || Number(contentLength) > maximumBytes)
  ) {
    await response.body.cancel();
    throw new GatewayFailure(
      502,
      "invalid_upstream_response",
      "The Lens API returned an invalid response.",
    );
  }

  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let receivedBytes = 0;
  while (true) {
    const result = await reader.read();
    if (result.done) break;
    receivedBytes += result.value.byteLength;
    if (receivedBytes > maximumBytes) {
      await reader.cancel();
      throw new GatewayFailure(
        502,
        "invalid_upstream_response",
        "The Lens API returned an invalid response.",
      );
    }
    chunks.push(result.value);
  }

  const body = new Uint8Array(receivedBytes);
  let offset = 0;
  for (const chunk of chunks) {
    body.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return body;
}

interface LensErrorResponse {
  readonly code: string;
  readonly message: string;
  readonly requestId: string;
}

function lensErrorResponse(
  response: Response,
  body: Uint8Array<ArrayBuffer> | null,
  id: string,
): LensErrorResponse | null {
  const mediaType = response.headers.get("content-type")?.split(";", 1)[0]?.trim().toLowerCase();
  if (
    mediaType !== "application/json" || response.headers.get("x-request-id") !== id || body === null
  ) {
    return null;
  }

  try {
    const value: unknown = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(body));
    if (typeof value !== "object" || value === null || Array.isArray(value)) return null;
    const record = value as Record<string, unknown>;
    if (
      Object.keys(record).some((key) => !["code", "message", "requestId"].includes(key)) ||
      Object.keys(record).length !== 3
    ) {
      return null;
    }
    if (
      typeof record.code !== "string" || !lensErrorCodePattern.test(record.code) ||
      typeof record.message !== "string" || record.requestId !== id
    ) {
      return null;
    }
    const contract = lensErrorContracts.find((candidate) =>
      candidate.status === response.status &&
      candidate.code === record.code &&
      candidate.message === record.message
    );
    if (contract === undefined) return null;
    return {
      code: contract.code,
      message: contract.message,
      requestId: id,
    };
  } catch {
    return null;
  }
}

function upstreamHeaders(
  request: Request,
  route: GatewayRoute,
  configuration: GatewayConfiguration,
  id: string,
): Headers {
  const headers = new Headers({
    accept: request.headers.get("accept") ?? "application/json",
    apikey: configuration.publishableKey,
    "x-request-id": id,
  });
  if (request.method === "POST") {
    headers.set("content-type", request.headers.get("content-type") ?? "application/json");
  }
  if (route.forwardsAuthorization) {
    const authorization = request.headers.get("authorization");
    if (authorization) headers.set("authorization", authorization);
  }
  if (route.forwardsInstallationMetadata) {
    for (const name of ["x-lens-installation-id", "x-lens-app-version"]) {
      const value = request.headers.get(name);
      if (value) headers.set(name, value);
    }
  }
  if (route.forwardsInstallationSecret) {
    const value = request.headers.get("x-lens-installation-secret");
    if (value) headers.set("x-lens-installation-secret", value);
  }
  return headers;
}

function gatewayResponse(
  upstream: Response,
  body: Uint8Array<ArrayBuffer> | null,
  id: string,
): Response {
  const headers = new Headers();
  for (const name of ["content-type", "content-language", "retry-after", "allow"]) {
    const value = upstream.headers.get(name);
    if (value) headers.set(name, value);
  }
  headers.set("cache-control", "no-store");
  headers.set("x-request-id", id);
  return new Response(body, {
    status: upstream.status,
    statusText: upstream.statusText,
    headers,
  });
}

function gatewayErrorResponse(
  upstream: Response,
  error: LensErrorResponse,
  id: string,
): Response {
  const headers = new Headers({
    "cache-control": "no-store",
    "content-type": "application/json; charset=utf-8",
    "x-request-id": id,
  });
  const retryAfter = upstream.headers.get("retry-after");
  if (error.code === "rate_limited" && retryAfter !== null && /^[1-9]\d*$/.test(retryAfter)) {
    headers.set("retry-after", retryAfter);
  }
  return new Response(JSON.stringify(error), { status: upstream.status, headers });
}

export async function handleGateway(
  request: Request,
  environment: GatewayEnvironment,
  fetcher: GatewayFetcher = fetch,
): Promise<Response> {
  const requestStartedAt = performance.now();
  const id = requestID(request);
  try {
    const publicURL = new URL(request.url);
    requireHTTPS(publicURL);

    const route = routes.get(publicURL.pathname);
    if (!route) {
      throw new GatewayFailure(
        404,
        "route_not_found",
        "The requested Lens API route does not exist.",
      );
    }
    if (!route.methods.includes(request.method)) {
      return jsonError(
        new GatewayFailure(405, "method_not_allowed", "The requested method is not supported."),
        id,
        request.method,
        { allow: route.methods.join(", ") },
      );
    }
    if (publicURL.search !== "") {
      throw new GatewayFailure(
        400,
        "invalid_request",
        "The requested endpoint does not accept query parameters.",
      );
    }

    const configuration = readGatewayConfiguration(environment);
    const requestTimeoutMilliseconds = Math.min(
      route.requestTimeoutMilliseconds,
      configuration.requestTimeoutCapMilliseconds,
    );
    const requestDeadline = requestStartedAt + requestTimeoutMilliseconds;
    if (request.method === "POST") requireJSON(request);
    let body: Uint8Array<ArrayBuffer> | undefined;
    if (request.method === "POST") {
      const remainingBodyMilliseconds = requestDeadline - performance.now();
      if (remainingBodyMilliseconds <= 0) {
        throw new GatewayFailure(504, "upstream_timeout", "The Lens API did not respond in time.");
      }
      const bodyUsesRequestDeadline = remainingBodyMilliseconds <=
        configuration.requestBodyTimeoutMilliseconds;
      body = await boundedBody(
        request,
        configuration.maximumBodyBytes,
        Math.min(configuration.requestBodyTimeoutMilliseconds, remainingBodyMilliseconds),
        bodyUsesRequestDeadline
          ? new GatewayFailure(504, "upstream_timeout", "The Lens API did not respond in time.")
          : new GatewayFailure(408, "request_timeout", "The request body did not arrive in time."),
      );
    }
    const upstreamURL = new URL(configuration.upstreamOrigin);
    upstreamURL.pathname = route.upstreamPath;

    const remainingRequestMilliseconds = requestDeadline - performance.now();
    if (remainingRequestMilliseconds <= 0) {
      throw new GatewayFailure(504, "upstream_timeout", "The Lens API did not respond in time.");
    }

    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), remainingRequestMilliseconds);
    try {
      const upstream = await fetcher(
        new Request(upstreamURL, {
          method: request.method,
          headers: upstreamHeaders(request, route, configuration, id),
          body,
          redirect: "manual",
          signal: controller.signal,
        }),
      );
      const isRedirect = upstream.status >= 300 && upstream.status < 400;
      if (isRedirect || upstream.status >= 500) {
        await upstream.body?.cancel();
        throw new GatewayFailure(
          502,
          "upstream_unavailable",
          "The Lens API is temporarily unavailable.",
        );
      }
      const responseBody = request.method === "HEAD"
        ? null
        : await boundedResponseBody(upstream, configuration.maximumResponseBytes);
      if (upstream.status >= 400) {
        const errorResponse = lensErrorResponse(upstream, responseBody, id);
        if (errorResponse === null) {
          throw new GatewayFailure(
            502,
            "invalid_upstream_response",
            "The Lens API returned an invalid response.",
          );
        }
        return gatewayErrorResponse(upstream, errorResponse, id);
      }
      return gatewayResponse(upstream, responseBody, id);
    } catch (error) {
      if (error instanceof GatewayFailure) throw error;
      if (controller.signal.aborted) {
        throw new GatewayFailure(504, "upstream_timeout", "The Lens API did not respond in time.");
      }
      throw new GatewayFailure(
        502,
        "upstream_unavailable",
        "The Lens API is temporarily unavailable.",
      );
    } finally {
      clearTimeout(timeout);
    }
  } catch (error) {
    if (error instanceof GatewayFailure) return jsonError(error, id, request.method);
    return jsonError(
      new GatewayFailure(
        500,
        "gateway_error",
        "The Lens API gateway could not process the request.",
      ),
      id,
      request.method,
    );
  }
}

export default {
  fetch(request: Request, environment: GatewayEnvironment): Promise<Response> {
    return handleGateway(request, environment);
  },
};
