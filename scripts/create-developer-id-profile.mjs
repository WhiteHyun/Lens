import { createPrivateKey, sign } from "node:crypto";
import { writeFile } from "node:fs/promises";

const apiBaseURL = "https://api.appstoreconnect.apple.com/v1";

function requiredEnvironment(name) {
  const value = process.env[name]?.trim();
  if (!value) {
    throw new Error(`Missing required environment variable: ${name}`);
  }
  return value;
}

function base64URL(value) {
  return Buffer.from(value).toString("base64url");
}

function normalizeSerial(value) {
  return value.replace(/^0+/, "").toUpperCase();
}

function makeToken({ issuerID, keyID, privateKeyPEM }) {
  const issuedAt = Math.floor(Date.now() / 1000);
  const header = base64URL(JSON.stringify({ alg: "ES256", kid: keyID, typ: "JWT" }));
  const payload = base64URL(
    JSON.stringify({
      aud: "appstoreconnect-v1",
      exp: issuedAt + 15 * 60,
      iss: issuerID,
    }),
  );
  const signingInput = `${header}.${payload}`;
  const signature = sign("sha256", Buffer.from(signingInput), {
    dsaEncoding: "ieee-p1363",
    key: createPrivateKey(privateKeyPEM),
  });
  return `${signingInput}.${signature.toString("base64url")}`;
}

async function request(token, path, options = {}) {
  const response = await fetch(`${apiBaseURL}${path}`, {
    ...options,
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
      ...options.headers,
    },
  });
  const body = await response.text();
  if (!response.ok) {
    throw new Error(`App Store Connect API ${response.status}: ${body}`);
  }
  return JSON.parse(body);
}

async function main() {
  const issuerID = requiredEnvironment("APP_STORE_CONNECT_ISSUER_ID");
  const keyID = requiredEnvironment("APP_STORE_CONNECT_KEY_ID");
  const privateKeyPEM = requiredEnvironment("APP_STORE_CONNECT_API_KEY_P8");
  const certificateSerial = normalizeSerial(requiredEnvironment("DEVELOPER_ID_CERTIFICATE_SERIAL"));
  const outputPath = requiredEnvironment("PROFILE_OUTPUT_PATH");
  const profileName = requiredEnvironment("PROFILE_NAME");
  const bundleIdentifier = requiredEnvironment("BUNDLE_IDENTIFIER");
  const token = makeToken({ issuerID, keyID, privateKeyPEM });

  const bundleQuery = new URLSearchParams({
    "filter[identifier]": bundleIdentifier,
    limit: "2",
  });
  const bundleResponse = await request(token, `/bundleIds?${bundleQuery}`);
  if (bundleResponse.data.length !== 1) {
    throw new Error(`Expected one Bundle ID for ${bundleIdentifier}, found ${bundleResponse.data.length}.`);
  }

  const certificateQuery = new URLSearchParams({
    "filter[certificateType]": "DEVELOPER_ID_APPLICATION",
    limit: "200",
  });
  const certificateResponse = await request(token, `/certificates?${certificateQuery}`);
  const certificate = certificateResponse.data.find(
    (candidate) => normalizeSerial(candidate.attributes.serialNumber) === certificateSerial,
  );
  if (!certificate) {
    throw new Error(`No Developer ID Application certificate matched serial ${certificateSerial}.`);
  }

  const profileResponse = await request(token, "/profiles", {
    body: JSON.stringify({
      data: {
        attributes: {
          name: profileName,
          profileType: "MAC_APP_DIRECT",
        },
        relationships: {
          bundleId: {
            data: { id: bundleResponse.data[0].id, type: "bundleIds" },
          },
          certificates: {
            data: [{ id: certificate.id, type: "certificates" }],
          },
        },
        type: "profiles",
      },
    }),
    method: "POST",
  });

  const profileContent = profileResponse.data.attributes.profileContent;
  if (!profileContent) {
    throw new Error("Created profile response did not contain profileContent.");
  }
  await writeFile(outputPath, Buffer.from(profileContent, "base64"), { mode: 0o600 });
  console.log(`Created ${profileResponse.data.attributes.name} (${profileResponse.data.id}).`);
}

await main();
