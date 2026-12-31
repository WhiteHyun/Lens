#!/usr/bin/env node

import {
  AuthSmokeError,
  readAuthSmokeConfig,
  requestEmailOtp,
  verifyEmailOtp,
} from "./email-otp-client.mjs";

async function main() {
  const command = process.argv[2];
  const config = readAuthSmokeConfig(process.env);

  if (command === "request") {
    console.log(JSON.stringify(await requestEmailOtp(config), null, 2));
    return;
  }

  if (command === "verify") {
    console.log(JSON.stringify(await verifyEmailOtp(config, process.env.LENS_AUTH_OTP), null, 2));
    return;
  }

  throw new AuthSmokeError("usage_request_or_verify");
}

try {
  await main();
} catch (error) {
  if (error instanceof AuthSmokeError) {
    console.error(JSON.stringify({ code: error.code, status: error.status }));
    process.exitCode = 1;
  } else {
    console.error(JSON.stringify({ code: "unexpected_failure", status: 0 }));
    process.exitCode = 1;
  }
}
