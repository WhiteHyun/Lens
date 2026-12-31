import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtemp, mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

const workflow = await readFile(new URL("../../.github/workflows/release.yml", import.meta.url), "utf8");
const stepScript = (name) => workflow.split(`      - name: ${name}\n`)[1]
  .split("\n      - name:")[0].split("        run: |\n")[1].replace(/^ {10}/gm, "");
const validation = stepScript("Validate tag and project version");
const exportScript = stepScript("Resolve packages, archive, and export app");
const archive = exportScript.match(/^xcodebuild archive \\\n(?:.*\\\n)*.*$/m)[0];
const keyLine = exportScript.indexOf("archived_supabase_key=");
const apiValidation = exportScript.slice(
  exportScript.indexOf("\n", keyLine) + 1,
  exportScript.indexOf('if [[ "${archived_supabase_url}"'),
).replaceAll("/usr/libexec/PlistBuddy", "PlistBuddy");

for (const scenario of [
  { name: "historical tag uses Lens and release environment values", modern: false, packagedAPI: "", status: 0 },
  { name: "current tag uses Lens-Production and source build settings", modern: true, packagedAPI: "https://current-api.example", status: 0 },
  { name: "current tag still requires the packaged API URL", modern: true, packagedAPI: "", status: 1 },
  {
    name: "Tuist tag builds the generated workspace",
    modern: true,
    packagedAPI: "https://current-api.example",
    status: 0,
    container: "-workspace Lens.xcworkspace",
  },
]) {
  test(scenario.name, async () => {
    const root = await mkdtemp(join(tmpdir(), "lens-release-test-"));
    try {
      const schemes = join(root, "Lens.xcodeproj/xcshareddata/xcschemes");
      await mkdir(schemes, { recursive: true });
      await writeFile(join(schemes, "Lens.xcscheme"), "");
      if (scenario.modern) await writeFile(join(schemes, "Lens-Production.xcscheme"), "");
      await writeFile(join(root, "settings"), [
        " MARKETING_VERSION = 1.0.6",
        " CURRENT_PROJECT_VERSION = 7",
        ...(scenario.modern ? [
          " LENS_SUPABASE_URL = https://current-auth.example",
          " LENS_LICENSE_API_BASE_URL = https://current-api.example",
        ] : []),
      ].join("\n") + "\n");

      const result = spawnSync("bash", ["-c", `set -euo pipefail
git() { if [[ "$1" == rev-list ]]; then echo fixture-commit; fi; }
xcodebuild() {
  printf '%s\\n' "$*" >> "$COMMAND_LOG"
  local action="$1" scheme
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == -scheme ]]; then scheme="$2"; break; fi
    shift
  done
  [[ -f "Lens.xcodeproj/xcshareddata/xcschemes/$scheme.xcscheme" ]] || return 64
  if [[ "$action" != archive ]]; then cat "$BUILD_SETTINGS_FILE"; fi
}
PlistBuddy() {
  [[ -n "$PACKAGED_API_URL" ]] || return 1
  printf '%s\\n' "$PACKAGED_API_URL"
}
${validation}
set -a
source "$GITHUB_ENV"
set +a
${archive}
${apiValidation}
`], {
        cwd: root,
        encoding: "utf8",
        env: {
          ...process.env,
          ...Object.fromEntries([
            "archive_path", "derived_data", "source_packages", "app_path",
            "DEVELOPER_ID_APPLICATION", "DEVELOPMENT_TEAM", "DEVELOPER_ID_PROFILE_SPECIFIER",
            "DEVELOPER_ID_CORE_PROFILE_SPECIFIER", "TEMP_KEYCHAIN",
          ].map((key) => [key, "unused"])),
          RELEASE_TAG: "v1.0.6",
          RUNNER_TEMP: root,
          GITHUB_RUN_ID: "123",
          LENS_SENTRY_DSN: "",
          LENS_AMPLITUDE_API_KEY: "",
          LEGACY_LENS_SUPABASE_URL: "https://legacy-auth.example",
          LENS_SUPABASE_PUBLISHABLE_KEY: "sb_publishable_fixture",
          GITHUB_ENV: join(root, "github-env"),
          COMMAND_LOG: join(root, "commands"),
          BUILD_SETTINGS_FILE: join(root, "settings"),
          PACKAGED_API_URL: scenario.packagedAPI,
          XCODE_CONTAINER: scenario.container ?? "-project Lens.xcodeproj",
        },
      });
      assert.equal(result.status, scenario.status, result.stderr);
      const settings = Object.fromEntries((await readFile(join(root, "github-env"), "utf8"))
        .trim().split("\n").map((line) => line.split("=")));
      const scheme = scenario.modern ? "Lens-Production" : "Lens";
      assert.equal(settings.RELEASE_SCHEME, scheme);
      assert.equal(settings.LENS_SUPABASE_URL,
        scenario.modern ? "https://current-auth.example" : "https://legacy-auth.example");
      assert.equal(settings.LENS_LICENSE_API_BASE_URL,
        scenario.modern ? "https://current-api.example" : "https://api.lens.whitehyun.com");
      const commands = (await readFile(join(root, "commands"), "utf8")).trim().split("\n");
      assert.equal(commands.length, 2);
      for (const command of commands) {
        assert.ok(command.includes(`-scheme ${scheme} `), command);
        assert.ok(command.includes(`${scenario.container ?? "-project Lens.xcodeproj"} `), command);
      }
      assert.ok(commands[1].startsWith("archive "));
      assert.ok(commands[1].includes(`LENS_SUPABASE_URL=${settings.LENS_SUPABASE_URL} `));
      assert.ok(commands[1].includes(`LENS_LICENSE_API_BASE_URL=${settings.LENS_LICENSE_API_BASE_URL} `));
    } finally {
      await rm(root, { recursive: true, force: true });
    }
  });
}
