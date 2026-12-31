# Lens Backend

This directory is the source boundary for the Lens account backend. It uses
Supabase Auth and PostgreSQL with TypeScript/Deno Edge Functions.

CloudKit remains authoritative for Personal/Shared Spaces, rules, Collections,
and CKShare roles. Captured traffic and device file paths remain local. Backend
code must not add a CloudKit-to-PostgreSQL dual-write path.

Team Spaces are an opt-in, separate
workspace for shared mock APIs. PostgreSQL holds the draft, membership and
published versions. A user may explicitly seed a new draft from a personal
Space once. The selected version and rule switches stay on the Mac.

## Local prerequisites

- Node.js 22.22.2 or newer and npm 12
- Docker Desktop or another Docker-compatible runtime for the full local stack
- A Cloudflare account only for preview or production gateway deployment

The project pins the Supabase CLI and Deno as development dependencies. Gateway
scripts invoke an exact Wrangler version through npm, so global installs are not
required and its deployment-only dependency tree does not inflate the lockfile.

```bash
cd backend
npm ci --strict-allow-scripts
npm run check
```

`npm run check` runs without Docker. To start Auth, PostgreSQL, the local email
inbox, and Edge Functions:

```bash
cp supabase/.env.example supabase/.env.local
npm start
npm run functions:serve
```

The local API defaults to `http://127.0.0.1:54321`; the local email inbox is at
`http://127.0.0.1:54324`. Run `npm run status` for generated local project keys.

To exercise the public `/v1` route contract locally, copy the ignored gateway
environment file, replace its publishable key with the local value, and start
the Worker after the functions are running:

```bash
cp gateway/.dev.vars.example gateway/.dev.vars
npm run gateway:dev
```

## Email OTP acceptance

Copy `.env.example` to `.env`, replace the public development project values,
and export those values into the current shell. Never place an OTP in a file.

```bash
npm run auth:request-otp
LENS_AUTH_OTP=123456 npm run auth:verify-otp
```

The verification command prints only a safe claim summary. It never prints the
access token or refresh token.

See [Deployment](docs/deployment.md) for the hosted development and production
setup.
