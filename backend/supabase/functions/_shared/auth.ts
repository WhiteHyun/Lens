import { createLocalJWKSet, decodeProtectedHeader, errors, importJWK, jwtVerify } from "jose";

const allowedAlgorithm = "ES256";
const authenticatedRole = "authenticated";
const defaultAudience = "authenticated";
const defaultCacheAgeMilliseconds = 5 * 60 * 1_000;
const maximumCacheAgeMilliseconds = 10 * 60 * 1_000;
const defaultStaleWindowMilliseconds = 5 * 60 * 1_000;
const defaultForcedRefreshCooldownMilliseconds = 30 * 1_000;
const defaultFetchTimeoutMilliseconds = 5 * 1_000;
const maximumJwksBytes = 64 * 1_024;
const maximumJwksKeys = 8;
const maximumTokenLength = 16 * 1_024;
const clockToleranceSeconds = 30;
const maximumTokenAgeSeconds = 65 * 60;

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const kidPattern = /^[A-Za-z0-9._:-]{1,128}$/;
const audiencePattern = /^[A-Za-z0-9._:-]{1,128}$/;
const requestIDPattern = /^[A-Za-z0-9._:-]{1,128}$/;
const compactJwtPattern = /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;

type LocalJwkSet = ReturnType<typeof createLocalJWKSet>;
type JwksDocument = Parameters<typeof createLocalJWKSet>[0];

export interface EnvironmentReader {
  get(name: string): string | undefined;
}

export interface AuthRuntimeConfig {
  readonly issuer: string;
  readonly audience: string;
  readonly jwksUrl: URL;
  readonly algorithm: typeof allowedAlgorithm;
}

export interface Principal {
  readonly userId: string;
  readonly sessionId: string;
  readonly role: typeof authenticatedRole;
  readonly authenticatedAt: number | null;
  readonly issuedAt: number;
  readonly expiresAt: number;
}

export interface AuthenticatedRequestContext {
  readonly principal: Principal;
  readonly requestId: string;
}

export type AuthenticatedHandler = (
  request: Request,
  context: AuthenticatedRequestContext,
) => Response | Promise<Response>;

export type LensAPIErrorCode =
  | "missing_token"
  | "invalid_token"
  | "token_expired"
  | "session_revoked"
  | "account_suspended"
  | "forbidden"
  | "identity_conflict"
  | "rate_limited"
  | "auth_dependency_unavailable";

export interface AuthVerifierOptions {
  readonly fetcher?: typeof fetch;
  readonly now?: () => number;
  readonly defaultCacheAgeMilliseconds?: number;
  readonly maximumCacheAgeMilliseconds?: number;
  readonly staleWindowMilliseconds?: number;
  readonly forcedRefreshCooldownMilliseconds?: number;
  readonly fetchTimeoutMilliseconds?: number;
}

export class AuthConfigurationError extends Error {
  constructor() {
    super("Lens API authentication configuration is invalid.");
    this.name = "AuthConfigurationError";
  }
}

export class AuthFailure extends Error {
  constructor(
    readonly code: LensAPIErrorCode,
    readonly status: number,
  ) {
    super(code);
    this.name = "AuthFailure";
  }
}

class JwksUnavailableError extends Error {
  constructor() {
    super("The authentication key service is unavailable.");
    this.name = "JwksUnavailableError";
  }
}

interface CachedJwks {
  readonly resolver: LocalJwkSet;
  readonly expiresAt: number;
  readonly staleUntil: number;
  readonly retain: boolean;
}

interface CachePolicy {
  readonly ageMilliseconds: number;
  readonly allowStale: boolean;
  readonly retain: boolean;
}

interface ErrorContract {
  readonly status: number;
  readonly message: string;
}

const errorContracts: Readonly<Record<LensAPIErrorCode, ErrorContract>> = Object.freeze({
  missing_token: { status: 401, message: "Authentication is required." },
  invalid_token: { status: 401, message: "The authentication token is invalid." },
  token_expired: { status: 401, message: "The authentication token has expired." },
  session_revoked: { status: 401, message: "The authentication session is no longer valid." },
  account_suspended: { status: 403, message: "The account is suspended." },
  forbidden: { status: 403, message: "The request is not permitted." },
  identity_conflict: { status: 409, message: "The identity conflicts with an existing account." },
  rate_limited: { status: 429, message: "Too many requests were made." },
  auth_dependency_unavailable: {
    status: 503,
    message: "Authentication is temporarily unavailable.",
  },
});

function isLocalHost(hostname: string): boolean {
  const normalized = hostname.startsWith("[") && hostname.endsWith("]")
    ? hostname.slice(1, -1)
    : hostname;
  return normalized === "localhost" || normalized === "127.0.0.1" || normalized === "::1";
}

function parseIssuer(value: string): URL {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new AuthConfigurationError();
  }

  const isSecure = url.protocol === "https:";
  const isLocal = url.protocol === "http:" && isLocalHost(url.hostname);
  if (
    (!isSecure && !isLocal) ||
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    url.pathname.endsWith("/") ||
    !url.pathname.endsWith("/auth/v1")
  ) {
    throw new AuthConfigurationError();
  }

  return url;
}

function issuerValue(environment: EnvironmentReader): string | undefined {
  const explicitIssuer = environment.get("SUPABASE_AUTH_ISSUER")?.trim();
  if (explicitIssuer) return explicitIssuer;

  const supabaseURLValue = environment.get("SUPABASE_URL")?.trim();
  if (!supabaseURLValue) return undefined;

  let supabaseURL: URL;
  try {
    supabaseURL = new URL(supabaseURLValue);
  } catch {
    throw new AuthConfigurationError();
  }

  const isSecure = supabaseURL.protocol === "https:";
  const isLocal = supabaseURL.protocol === "http:" && isLocalHost(supabaseURL.hostname);
  if (
    (!isSecure && !isLocal) ||
    supabaseURL.username ||
    supabaseURL.password ||
    supabaseURL.search ||
    supabaseURL.hash ||
    (supabaseURL.pathname !== "" && supabaseURL.pathname !== "/")
  ) {
    throw new AuthConfigurationError();
  }

  return new URL("/auth/v1", supabaseURL).toString();
}

export function readAuthRuntimeConfig(
  environment: EnvironmentReader = Deno.env,
): AuthRuntimeConfig {
  const configuredIssuer = issuerValue(environment);
  const audience = environment.get("SUPABASE_JWT_AUDIENCE")?.trim() ?? defaultAudience;
  if (!configuredIssuer || !audiencePattern.test(audience)) {
    throw new AuthConfigurationError();
  }

  const issuerUrl = parseIssuer(configuredIssuer);
  const issuer = issuerUrl.toString();
  const jwksUrl = new URL(`${issuer}/.well-known/jwks.json`);
  return Object.freeze({ issuer, audience, jwksUrl, algorithm: allowedAlgorithm });
}

function requestID(request: Request): string {
  const supplied = request.headers.get("x-request-id")?.trim();
  return supplied && requestIDPattern.test(supplied) ? supplied : crypto.randomUUID();
}

export function lensAPIErrorResponse(
  code: LensAPIErrorCode,
  requestId: string,
  retryAfterSeconds?: number,
): Response {
  const contract = errorContracts[code];
  const headers = new Headers({
    "cache-control": "no-store",
    "content-type": "application/json; charset=utf-8",
    "x-request-id": requestId,
  });
  if (
    code === "rate_limited" &&
    retryAfterSeconds !== undefined &&
    Number.isInteger(retryAfterSeconds) &&
    retryAfterSeconds > 0
  ) {
    headers.set("retry-after", String(retryAfterSeconds));
  }

  return new Response(
    JSON.stringify({ code, message: contract.message, requestId }),
    { status: contract.status, headers },
  );
}

function extractBearerToken(header: string | null): string {
  if (header === null || header.length === 0) {
    throw new AuthFailure("missing_token", 401);
  }
  if (header !== header.trim() || !header.startsWith("Bearer ")) {
    throw new AuthFailure("invalid_token", 401);
  }

  const token = header.slice("Bearer ".length);
  if (
    token.length === 0 ||
    token.length > maximumTokenLength ||
    !compactJwtPattern.test(token)
  ) {
    throw new AuthFailure("invalid_token", 401);
  }
  return token;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isP256Coordinate(value: unknown): value is string {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{43}$/.test(value)) return false;
  try {
    const standard = value.replaceAll("-", "+").replaceAll("_", "/") + "=";
    const decoded = atob(standard);
    if (decoded.length !== 32) return false;
    return btoa(decoded).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "") === value;
  } catch {
    return false;
  }
}

async function parseJwksDocument(value: unknown): Promise<JwksDocument> {
  if (!isRecord(value) || !Array.isArray(value.keys)) {
    throw new JwksUnavailableError();
  }
  if (value.keys.length === 0 || value.keys.length > maximumJwksKeys) {
    throw new JwksUnavailableError();
  }

  const seenKeyIDs = new Set<string>();
  for (const key of value.keys) {
    if (!isRecord(key)) throw new JwksUnavailableError();
    const keyID = key.kid;
    if (
      typeof keyID !== "string" ||
      !kidPattern.test(keyID) ||
      seenKeyIDs.has(keyID) ||
      key.kty !== "EC" ||
      key.crv !== "P-256" ||
      key.alg !== allowedAlgorithm ||
      !isP256Coordinate(key.x) ||
      !isP256Coordinate(key.y) ||
      "d" in key ||
      (key.use !== undefined && key.use !== "sig") ||
      (key.key_ops !== undefined &&
        (!Array.isArray(key.key_ops) || !key.key_ops.includes("verify")))
    ) {
      throw new JwksUnavailableError();
    }
    seenKeyIDs.add(keyID);
  }

  const jwks = { keys: value.keys as JwksDocument["keys"] };
  try {
    await Promise.all(jwks.keys.map(async (key) => {
      const imported = await importJWK(key, allowedAlgorithm);
      if (!(imported instanceof CryptoKey)) throw new JwksUnavailableError();
      await crypto.subtle.verify(
        { name: "ECDSA", hash: "SHA-256" },
        imported,
        new Uint8Array(64),
        new Uint8Array(),
      );
    }));
  } catch {
    throw new JwksUnavailableError();
  }
  return jwks;
}

function cachePolicy(
  headers: Headers,
  fallback: number,
  maximum: number,
): CachePolicy {
  const cacheControl = headers.get("cache-control")?.toLowerCase();
  const directives = cacheControl?.split(",").map((directive) => directive.trim()) ?? [];
  const noStore = directives.includes("no-store");
  const noCache = directives.includes("no-cache");
  if (noStore) return { ageMilliseconds: 0, allowStale: false, retain: false };
  if (noCache) return { ageMilliseconds: 0, allowStale: false, retain: true };

  let cacheAge = fallback;
  if (directives.length > 0) {
    const ageDirective = directives.find((directive) => directive.startsWith("s-maxage=")) ??
      directives.find((directive) => directive.startsWith("max-age="));
    if (ageDirective) {
      const seconds = Number(ageDirective.slice(ageDirective.indexOf("=") + 1));
      if (Number.isFinite(seconds) && seconds >= 0) cacheAge = seconds * 1_000;
    }
  }

  const ageSeconds = Number(headers.get("age") ?? 0);
  const existingAge = Number.isFinite(ageSeconds) && ageSeconds > 0 ? ageSeconds * 1_000 : 0;
  const ageMilliseconds = Math.max(0, Math.min(cacheAge, maximum) - existingAge);
  return {
    ageMilliseconds,
    allowStale: ageMilliseconds > 0,
    retain: true,
  };
}

async function readBoundedBody(response: Response): Promise<string> {
  if (!response.body) throw new JwksUnavailableError();
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let byteCount = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      byteCount += value.byteLength;
      if (byteCount > maximumJwksBytes) {
        await reader.cancel("JWKS response exceeds the maximum size.");
        throw new JwksUnavailableError();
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
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    throw new JwksUnavailableError();
  }
}

class BoundedJwksCache {
  private readonly fetcher: typeof fetch;
  private readonly now: () => number;
  private readonly defaultCacheAge: number;
  private readonly maximumCacheAge: number;
  private readonly staleWindow: number;
  private readonly forcedRefreshCooldown: number;
  private readonly fetchTimeout: number;
  private cached: CachedJwks | undefined;
  private refreshTask: Promise<CachedJwks> | undefined;
  private lastForcedRefreshAt: number | undefined;

  constructor(
    private readonly url: URL,
    options: AuthVerifierOptions,
  ) {
    this.fetcher = options.fetcher ?? fetch;
    this.now = options.now ?? Date.now;
    this.defaultCacheAge = boundedOption(
      options.defaultCacheAgeMilliseconds,
      defaultCacheAgeMilliseconds,
      maximumCacheAgeMilliseconds,
    );
    this.maximumCacheAge = boundedOption(
      options.maximumCacheAgeMilliseconds,
      maximumCacheAgeMilliseconds,
      maximumCacheAgeMilliseconds,
    );
    this.staleWindow = boundedOption(
      options.staleWindowMilliseconds,
      defaultStaleWindowMilliseconds,
      maximumCacheAgeMilliseconds,
    );
    this.forcedRefreshCooldown = boundedOption(
      options.forcedRefreshCooldownMilliseconds,
      defaultForcedRefreshCooldownMilliseconds,
      maximumCacheAgeMilliseconds,
    );
    this.fetchTimeout = boundedOption(
      options.fetchTimeoutMilliseconds,
      defaultFetchTimeoutMilliseconds,
      30 * 1_000,
    );
  }

  async resolver(forceRefresh = false): Promise<LocalJwkSet> {
    const now = this.now();
    if (!forceRefresh && this.cached && now < this.cached.expiresAt) {
      return this.cached.resolver;
    }
    if (forceRefresh && this.refreshTask) {
      return (await this.refreshTask).resolver;
    }
    if (
      forceRefresh &&
      this.cached &&
      this.lastForcedRefreshAt !== undefined &&
      now - this.lastForcedRefreshAt < this.forcedRefreshCooldown
    ) {
      return this.cached.resolver;
    }

    try {
      return (await this.refresh(forceRefresh)).resolver;
    } catch (error) {
      if (!forceRefresh && this.cached && this.now() < this.cached.staleUntil) {
        return this.cached.resolver;
      }
      if (error instanceof JwksUnavailableError) throw error;
      throw new JwksUnavailableError();
    }
  }

  private async refresh(forceRefresh: boolean): Promise<CachedJwks> {
    if (this.refreshTask) return await this.refreshTask;

    const task = this.fetchJwks();
    this.refreshTask = task;
    try {
      const result = await task;
      if (forceRefresh) this.lastForcedRefreshAt = this.now();
      this.cached = result.retain ? result : undefined;
      return result;
    } finally {
      if (this.refreshTask === task) this.refreshTask = undefined;
    }
  }

  private async fetchJwks(): Promise<CachedJwks> {
    let response: Response;
    try {
      response = await this.fetcher(this.url, {
        headers: { accept: "application/json" },
        signal: AbortSignal.timeout(this.fetchTimeout),
      });
    } catch {
      throw new JwksUnavailableError();
    }
    if (!response.ok) throw new JwksUnavailableError();

    const declaredLength = Number(response.headers.get("content-length") ?? 0);
    if (Number.isFinite(declaredLength) && declaredLength > maximumJwksBytes) {
      throw new JwksUnavailableError();
    }

    const body = await readBoundedBody(response);

    let parsed: unknown;
    try {
      parsed = JSON.parse(body);
    } catch {
      throw new JwksUnavailableError();
    }
    const jwks = await parseJwksDocument(parsed);
    const fetchedAt = this.now();
    const policy = cachePolicy(
      response.headers,
      this.defaultCacheAge,
      this.maximumCacheAge,
    );
    const expiresAt = fetchedAt + policy.ageMilliseconds;
    return {
      resolver: createLocalJWKSet(jwks),
      expiresAt,
      staleUntil: policy.allowStale ? expiresAt + this.staleWindow : expiresAt,
      retain: policy.retain,
    };
  }
}

function boundedOption(value: number | undefined, fallback: number, maximum: number): number {
  if (value === undefined) return fallback;
  if (!Number.isFinite(value) || value < 0 || value > maximum) {
    throw new AuthConfigurationError();
  }
  return value;
}

function validateProtectedHeader(token: string): void {
  let header: ReturnType<typeof decodeProtectedHeader>;
  try {
    header = decodeProtectedHeader(token);
  } catch {
    throw new AuthFailure("invalid_token", 401);
  }
  if (
    header.alg !== allowedAlgorithm ||
    typeof header.kid !== "string" ||
    !kidPattern.test(header.kid) ||
    (header.typ !== undefined && header.typ !== "JWT")
  ) {
    throw new AuthFailure("invalid_token", 401);
  }
}

function isIntegerClaim(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value);
}

export class AuthVerifier {
  private readonly jwks: BoundedJwksCache;
  private readonly now: () => number;

  constructor(
    private readonly config: AuthRuntimeConfig,
    options: AuthVerifierOptions = {},
  ) {
    if (config.algorithm !== allowedAlgorithm) throw new AuthConfigurationError();
    this.now = options.now ?? Date.now;
    this.jwks = new BoundedJwksCache(config.jwksUrl, options);
  }

  static fromEnvironment(
    environment: EnvironmentReader = Deno.env,
    options: AuthVerifierOptions = {},
  ): AuthVerifier {
    return new AuthVerifier(readAuthRuntimeConfig(environment), options);
  }

  async authenticate(request: Request): Promise<Principal> {
    return await this.verifyToken(extractBearerToken(request.headers.get("authorization")));
  }

  async verifyToken(token: string): Promise<Principal> {
    if (token.length > maximumTokenLength || !compactJwtPattern.test(token)) {
      throw new AuthFailure("invalid_token", 401);
    }
    validateProtectedHeader(token);

    try {
      let resolver = await this.jwks.resolver();
      try {
        return await this.verify(token, resolver);
      } catch (error) {
        if (!(error instanceof errors.JWKSNoMatchingKey)) throw error;
      }

      resolver = await this.jwks.resolver(true);
      try {
        return await this.verify(token, resolver);
      } catch (error) {
        if (error instanceof errors.JWKSNoMatchingKey) {
          throw new AuthFailure("invalid_token", 401);
        }
        throw error;
      }
    } catch (error) {
      if (error instanceof AuthFailure) throw error;
      if (error instanceof errors.JWTExpired) {
        throw new AuthFailure("token_expired", 401);
      }
      if (error instanceof JwksUnavailableError) {
        throw new AuthFailure("auth_dependency_unavailable", 503);
      }
      throw new AuthFailure("invalid_token", 401);
    }
  }

  private async verify(token: string, resolver: LocalJwkSet): Promise<Principal> {
    const currentDate = new Date(this.now());
    const { payload } = await jwtVerify(token, resolver, {
      algorithms: [this.config.algorithm],
      audience: this.config.audience,
      issuer: this.config.issuer,
      clockTolerance: clockToleranceSeconds,
      currentDate,
      maxTokenAge: maximumTokenAgeSeconds,
      requiredClaims: ["exp", "iat", "sub", "role", "session_id"],
    });

    if (payload.role !== authenticatedRole) {
      throw new AuthFailure("forbidden", 403);
    }

    const nowSeconds = Math.floor(currentDate.getTime() / 1_000);
    if (
      typeof payload.sub !== "string" ||
      !uuidPattern.test(payload.sub) ||
      typeof payload.session_id !== "string" ||
      !uuidPattern.test(payload.session_id) ||
      !isIntegerClaim(payload.iat) ||
      !isIntegerClaim(payload.exp) ||
      (payload.nbf !== undefined && !isIntegerClaim(payload.nbf)) ||
      payload.iat > nowSeconds + clockToleranceSeconds ||
      payload.exp <= payload.iat
    ) {
      throw new AuthFailure("invalid_token", 401);
    }

    const authenticatedAt = authenticationTimestamp(payload.amr, nowSeconds);

    return Object.freeze({
      userId: payload.sub,
      sessionId: payload.session_id,
      role: authenticatedRole,
      authenticatedAt,
      issuedAt: payload.iat,
      expiresAt: payload.exp,
    });
  }
}

function authenticationTimestamp(value: unknown, nowSeconds: number): number | null {
  if (value === undefined) return null;
  if (!Array.isArray(value) || value.length === 0 || value.length > 16) {
    throw new AuthFailure("invalid_token", 401);
  }

  let latest: number | null = null;
  for (const entry of value) {
    if (typeof entry !== "object" || entry === null || Array.isArray(entry)) {
      throw new AuthFailure("invalid_token", 401);
    }
    const method = (entry as Record<string, unknown>).method;
    const timestamp = (entry as Record<string, unknown>).timestamp;
    if (
      typeof method !== "string" ||
      method.length === 0 ||
      method.length > 64 ||
      !isIntegerClaim(timestamp) ||
      timestamp < 0 ||
      timestamp > nowSeconds + clockToleranceSeconds
    ) {
      throw new AuthFailure("invalid_token", 401);
    }
    latest = latest === null ? timestamp : Math.max(latest, timestamp);
  }
  return latest;
}

export function withAuthentication(
  verifier: AuthVerifier,
  handler: AuthenticatedHandler,
): (request: Request) => Promise<Response> {
  return async (request) => {
    const requestId = requestID(request);
    try {
      const principal = await verifier.authenticate(request);
      return await handler(request, Object.freeze({ principal, requestId }));
    } catch (error) {
      if (error instanceof AuthFailure) {
        return lensAPIErrorResponse(error.code, requestId);
      }
      throw error;
    }
  };
}
