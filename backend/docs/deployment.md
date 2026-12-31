# Supabase environments and deployment

## macOS schemes

Select a scheme to keep Supabase authentication and the Lens account API in the
same environment. Both schemes use the existing Lens app target.

| Scheme | Run / Test / Analyze | Profile / Archive | Backend settings |
| --- | --- | --- | --- |
| `Lens-Development` | `Debug` | `Release-Development` | `Config/Development.xcconfig` |
| `Lens-Production` | `Debug-Production` | `Release` | `Config/Production.xcconfig` |

`Debug-Production` retains Debug compiler options and development signing for
debugging against the production backend. The original `Lens` scheme remains
compatible with existing scripts: Debug uses development, Release uses production.
These schemes select Supabase/account API environments; they do not create
separate app installations or local databases.

Copy `Config/Local.Development.xcconfig.example` to
`Config/Local.Development.xcconfig` and set the development publishable key.
For local production debugging, copy `Config/Local.Production.xcconfig.example`
to `Config/Local.Production.xcconfig` and set the production publishable key.
Both local files are ignored. Migrate the key from the old `Config/Local.xcconfig`,
which is no longer loaded.

Each environment provides `LENS_SUPABASE_URL`,
`LENS_SUPABASE_PUBLISHABLE_KEY`, and `LENS_LICENSE_API_BASE_URL`. Xcode embeds
them as `LensSupabaseURL`, `LensSupabasePublishableKey`, and `LensAPIBaseURL` in
`Info.plist`, so launching the built app outside Xcode uses the same endpoints.
Missing or malformed API configuration fails without falling back to production.
Debug builds still support explicit process-environment overrides for local
testing; override all related values together when changing projects.

The hosted development API is `https://api-dev.lens.whitehyun.com`. To use a
local gateway instead, point its Supabase origin and public key at
`lens-development`, run `npm run gateway:dev` from `backend`, and set
`LENS_LICENSE_API_BASE_URL = http:/$()/127.0.0.1:8787` in the development local
xcconfig. Do not set the API base URL to a direct Supabase functions URL:
the gateway translates `/v1/account/bootstrap` to `/functions/v1/account-bootstrap`.

Release CI explicitly uses `Lens-Production` with `Release` and verifies the
packaged authentication and API settings before publishing.
When rebuilding a historical tag without `Lens-Production`, it uses that tag's
`Lens` scheme and the `release` environment's `LENS_SUPABASE_URL` variable.
Those older apps hardcode the production API origin and do not contain
`LensAPIBaseURL`, so only their packaged authentication settings are checked.

## Project boundary

Create two hosted projects under the same Supabase organization:

- `lens-development` for integration and acceptance;
- `lens-production` for released builds.

Never share signing keys, SMTP credentials, database passwords, service-role
keys, or project references between environments. The macOS app receives only
the environment's URL and publishable key.

The GitHub `release` environment must define `LENS_SUPABASE_PUBLISHABLE_KEY`.
Release CI resolves both endpoint URLs from the Production build configuration.
Release archives fail before signing when these values are missing
or malformed, and the workflow verifies all three values in the exported app's
`Info.plist`. Packaged builds
require the modern `sb_publishable_` key format; legacy anon JWT keys are
limited to debug/test overrides. Release builds ignore process-environment auth
overrides and always use the packaged origin and key.

## One-time development setup

Account access is required for these external steps:

1. Create `lens-development` in the Supabase Dashboard.
2. Configure an asymmetric JWT signing key and record the issuer, algorithm,
   audience, and JWKS URL.
3. Configure SMTP and copy `supabase/templates/magic_link.html` into the hosted
   Magic Link/OTP template.
4. Mirror `supabase/config.toml`: 3600-second access tokens, refresh rotation,
   six-digit OTP, 600-second OTP expiry, 60-second resend interval, and the
   `lens://auth/callback**` redirect allow-list entry.
5. Create a Google OAuth **Web application** client with the callback
   `https://<project-ref>.supabase.co/auth/v1/callback`, then enable Google in
   Supabase Authentication > Providers. Keep the client secret only in Supabase.
6. Generate a distinct `LENS_CREDENTIAL_PEPPER` with at least 32 random
   characters and assign its initial `LENS_CREDENTIAL_PEPPER_VERSION` (for
   example `1`).
7. Link this checkout, configure server-only values, and deploy the functions:

   ```bash
   npm exec -- supabase login
   npm exec -- supabase link --project-ref <development-project-ref>
   npm exec -- supabase secrets set \
     LENS_ENVIRONMENT=development \
     LENS_API_VERSION=v1 \
     LENS_CREDENTIAL_PEPPER="$LENS_CREDENTIAL_PEPPER" \
     LENS_CREDENTIAL_PEPPER_VERSION=1
   npm exec -- supabase db push
   # The shared auth verifier imports jose through this import map.
   npm exec -- supabase functions deploy health --import-map supabase/functions/deno.json
   npm exec -- supabase functions deploy account-bootstrap --import-map supabase/functions/deno.json
   npm exec -- supabase functions deploy account-delete --import-map supabase/functions/deno.json
   npm exec -- supabase functions deploy account-deletion-reconcile --import-map supabase/functions/deno.json
   ```

   Supabase injects `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` into hosted
   functions. Do not configure or expose the service-role key in the app or
   gateway. Hosted functions derive the JWT issuer from `SUPABASE_URL` and use
   the `authenticated` audience by default; the platform reserves the
   `SUPABASE_` prefix for its own variables, so do not try to upload
   `SUPABASE_AUTH_ISSUER` or `SUPABASE_JWT_AUDIENCE` as custom secrets.

   Configure an internal scheduler to `POST` the direct Supabase URL for
   `account-deletion-reconcile` once per minute with
   `Authorization: Bearer <SUPABASE_SERVICE_ROLE_KEY>`. Do not forward this
   function through the public API gateway. It retries jobs both before and
   after the durable Auth-deletion checkpoint.

8. Verify email OTP, Google sign-in, sign-out and account deletion against the
   hosted project.

Do not save the access token, database password, OTP, SMTP password, or service
role key in this repository or shell history.

## Production and API domain

Repeat the configuration with production values in a separate
`lens-production` project only after development acceptance passes:

```bash
npm exec -- supabase link --project-ref <production-project-ref>
npm exec -- supabase secrets set LENS_ENVIRONMENT=production
```

Development uses `api-dev.lens.whitehyun.com` for the account API.

A Cloudflare Worker Custom Domain owns
`https://api.lens.whitehyun.com`, preserving the existing `/v1/...` client
contract while forwarding to Supabase's `/functions/v1/...` origin paths. A
Supabase custom domain alone is not selected because it does not remove the
function-path prefix.

Register the apex domain and activate its Cloudflare zone before deploying the
Worker. The production Custom Domain route then owns DNS and TLS for the API
hostname. Configure only the production Supabase root URL and publishable key in
the Worker; never give the gateway a service-role key.

DNS creation, gateway deployment, TLS activation, and traffic switching are
explicit production operations. Keep the default Supabase project URL active
until the health check passes through both routes:

```text
GET https://<production-project>.supabase.co/functions/v1/health
GET https://api.lens.whitehyun.com/v1/health
```

The health route returns only service name, environment, API version, and a
request ID. Account functions remain JWT-protected at the shared
Lens middleware boundary.

Bootstrap the preview Worker with both development values in one deployment.
Afterward, code-only preview updates may use `npm run gateway:deploy:preview`.

```bash
cp gateway/.secrets.preview.example gateway/.secrets.preview
chmod 600 gateway/.secrets.preview
# Replace both placeholder values in a local editor.
npm run gateway:deploy:preview:with-secrets
rm gateway/.secrets.preview
```

For the initial deployment or a secret rotation, upload both production values
and Worker code in one version. Sequential `wrangler secret put` commands each
deploy immediately and must not be used for this cutover.

```bash
cp gateway/.secrets.production.example gateway/.secrets.production
chmod 600 gateway/.secrets.production
# Replace both placeholder values in a local editor.
npm run gateway:deploy:production:with-secrets
rm gateway/.secrets.production

# Later code-only deployment after both secrets exist
npm run gateway:deploy:production

# Emergency rollback to the previous deployed Worker version
npm run gateway:rollback:production
```

## Rotation

- Rotate leaked SMTP, service-role, or provider secrets immediately and redeploy
  affected functions.
- JWT signing-key rotation must preserve old and new public keys during the
  bounded overlap.
- Protected functions use the shared Lens JWT middleware and set platform
  `verify_jwt = false` so direct and gateway routes return the same stable Lens
  error envelope.
- A publishable key may ship in the app; service-role and provider secrets may
  not.
- Rotate the credential pepper with a bounded overlap: deploy the new pepper
  and version as `LENS_CREDENTIAL_PEPPER` and
  `LENS_CREDENTIAL_PEPPER_VERSION`, while retaining the old pair as
  `LENS_PREVIOUS_CREDENTIAL_PEPPER` and
  `LENS_PREVIOUS_CREDENTIAL_PEPPER_VERSION`. Successful bootstrap and
  deletion requests rewrite matching installation digests to the current
  version. Keep the previous pair until the
  development acceptance matrix and production migration telemetry show no
  active previous-version rows, then remove both previous variables together.
  Never reuse a version for different pepper material.
- Remove stale development users and acceptance inbox data on a regular cadence.
