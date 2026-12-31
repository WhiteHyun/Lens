const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export class AuthSmokeError extends Error {
  constructor(code, status = 0) {
    super(`Email OTP smoke test failed (${code}).`);
    this.name = "AuthSmokeError";
    this.code = code;
    this.status = status;
  }
}

export function readAuthSmokeConfig(environment) {
  const baseUrl = environment.SUPABASE_URL?.trim();
  const publishableKey = environment.SUPABASE_PUBLISHABLE_KEY?.trim();
  const email = environment.LENS_AUTH_TEST_EMAIL?.trim().toLowerCase();

  let url;
  try {
    url = new URL(baseUrl);
  } catch {
    throw new AuthSmokeError("invalid_supabase_url");
  }

  const localHttp = url.protocol === "http:" && ["127.0.0.1", "localhost"].includes(url.hostname);
  if (url.protocol !== "https:" && !localHttp) throw new AuthSmokeError("insecure_supabase_url");
  if (!publishableKey || publishableKey.length < 16) throw new AuthSmokeError("missing_publishable_key");
  if (!email || !email.includes("@")) throw new AuthSmokeError("invalid_test_email");

  return { baseUrl: url.origin, publishableKey, email };
}

async function responseJson(response) {
  try {
    return await response.json();
  } catch {
    return {};
  }
}

function authHeaders(config) {
  return {
    apikey: config.publishableKey,
    "content-type": "application/json",
    "x-client-info": "lens-backend-ps-168-smoke",
  };
}

function apiError(body, status) {
  const code = typeof body?.error_code === "string"
    ? body.error_code
    : typeof body?.code === "string"
    ? body.code
    : `http_${status}`;
  return new AuthSmokeError(code, status);
}

export async function requestEmailOtp(config, fetchImpl = fetch) {
  const response = await fetchImpl(`${config.baseUrl}/auth/v1/otp`, {
    method: "POST",
    headers: authHeaders(config),
    body: JSON.stringify({ email: config.email, create_user: true }),
  });
  const body = await responseJson(response);
  if (!response.ok) throw apiError(body, response.status);
  return { status: "otp_requested" };
}

function decodeJwt(token) {
  const segments = token.split(".");
  if (segments.length !== 3) throw new AuthSmokeError("invalid_access_token");
  try {
    return {
      header: JSON.parse(Buffer.from(segments[0], "base64url").toString("utf8")),
      claims: JSON.parse(Buffer.from(segments[1], "base64url").toString("utf8")),
    };
  } catch {
    throw new AuthSmokeError("invalid_access_token");
  }
}

function includesAudience(audience, expected) {
  return audience === expected || (Array.isArray(audience) && audience.includes(expected));
}

export async function verifyEmailOtp(config, token, fetchImpl = fetch, now = Date.now()) {
  if (!/^\d{6}$/.test(token ?? "")) throw new AuthSmokeError("invalid_otp_format");

  const response = await fetchImpl(`${config.baseUrl}/auth/v1/verify`, {
    method: "POST",
    headers: authHeaders(config),
    body: JSON.stringify({ email: config.email, token, type: "email" }),
  });
  const body = await responseJson(response);
  if (!response.ok) throw apiError(body, response.status);

  if (
    typeof body.access_token !== "string" ||
    typeof body.refresh_token !== "string" ||
    typeof body.user?.id !== "string"
  ) {
    throw new AuthSmokeError("invalid_session_response");
  }

  const { header, claims } = decodeJwt(body.access_token);
  if (header.alg !== "ES256" || typeof header.kid !== "string" || !header.kid) {
    throw new AuthSmokeError("invalid_algorithm");
  }
  const issuer = `${config.baseUrl}/auth/v1`;
  if (claims.iss !== issuer) throw new AuthSmokeError("invalid_issuer");
  if (!includesAudience(claims.aud, "authenticated")) throw new AuthSmokeError("invalid_audience");
  if (claims.role !== "authenticated") throw new AuthSmokeError("invalid_role");
  if (!uuidPattern.test(claims.sub) || claims.sub !== body.user.id) {
    throw new AuthSmokeError("invalid_subject");
  }
  if (!uuidPattern.test(claims.session_id)) throw new AuthSmokeError("invalid_session_id");
  if (!Number.isInteger(claims.exp) || claims.exp * 1000 <= now) {
    throw new AuthSmokeError("expired_access_token");
  }

  const jwksResponse = await fetchImpl(`${issuer}/.well-known/jwks.json`, {
    headers: {
      apikey: config.publishableKey,
      "x-client-info": "lens-backend-ps-168-smoke",
    },
  });
  const jwks = await responseJson(jwksResponse);
  if (!jwksResponse.ok) throw apiError(jwks, jwksResponse.status);
  const signingKey = Array.isArray(jwks.keys)
    ? jwks.keys.find((key) => key?.kid === header.kid)
    : undefined;
  const hasInvalidUse = signingKey?.use !== undefined && signingKey.use !== "sig";
  if (
    signingKey?.kty !== "EC" ||
    signingKey?.crv !== "P-256" ||
    signingKey?.alg !== "ES256" ||
    hasInvalidUse
  ) {
    throw new AuthSmokeError("invalid_jwks");
  }

  return {
    status: "session_verified",
    subject: claims.sub,
    sessionId: claims.session_id,
    audience: "authenticated",
    role: claims.role,
    issuer,
    algorithm: header.alg,
    keyType: signingKey.kty,
    curve: signingKey.crv,
    expiresAt: new Date(claims.exp * 1000).toISOString(),
  };
}
