# Releasing

Lens updates itself with Sparkle 2 from `https://whitehyun.github.io/lens-updates/appcast.xml`, served by the public repository `WhiteHyun/lens-updates`.

## Release

Pushing a `vX.Y.Z` tag runs `.github/workflows/release.yml`. The workflow:

1. Verifies that the tag is on `main`, matches `MARKETING_VERSION`, and has a
   `CURRENT_PROJECT_VERSION` greater than the published Sparkle build.
2. Creates a temporary keychain under `RUNNER_TEMP`, imports the Developer ID
   identity and CloudKit-capable provisioning profile, and stores a temporary
   notarytool profile.
3. Archives and exports `Lens.app` with the Developer ID distribution method so
   nested Sparkle services are re-signed, then creates and notarizes
   `Lens-<version>.dmg` and verifies the signature and Gatekeeper assessment.
4. Generates a DMG-only appcast, updates `download/index.html`, and pushes the
   result to `WhiteHyun/lens-updates`. Only the DMGs the feed lists stay (the
   newest three): `generate_sparkle_appcast.sh` deletes `old_updates/`, where
   Sparkle moves the rest, because GitHub Pages limits a site to 1 GB. An older
   DMG is in the git history of `lens-updates`; 1.0.0 to 1.11.0 are at
   `1f5edb752`.
5. Restores the runner's original keychain search list and deletes every
   temporary credential file whether the release succeeds or fails.

Before tagging, bump both app version values. Sparkle compares
`CURRENT_PROJECT_VERSION`, so it must increase for every release even when
`MARKETING_VERSION` changes.

When the release has news, `WhatsNewReleases.all`
(`Modules/UI/WhatsNewUI/Sources/WhatsNewReleases.swift`) must name the same
`MARKETING_VERSION`: an entry above the shipped version shows nobody in that
release.

The release-prep PR, right before tagging, also adds the version's notes in
English and Korean to `website/releases/notes.js`. The file has one entry per
minor version: a new minor gets a new entry (headline, summary, three to six
changes), and a patch joins its minor's `releases` with the release day as
`date`. A patch's change, when people can see one, replaces or folds into one
of the entry's, which keeps three to six. For a version with a What's New,
start from its copy in `WhatsNewReleases.all`. That file is the only place
release notes are written: `lens.whitehyun.com/releases/` lists it (the app's
What's New › All Release Notes opens that page), and the PR body can say the
same thing. The appcast has no notes and keeps only the three newest versions.
Don't add notes to `main` before that PR: the site deploys from `main`, and
`notes.js` is public. Run `node --test website/releases/` before merging; CI
doesn't.

The `release` GitHub Environment contains:

```text
APP_STORE_CONNECT_API_KEY_P8
APP_STORE_CONNECT_ISSUER_ID
APP_STORE_CONNECT_KEY_ID
DEVELOPER_ID_CORE_PROVISIONING_PROFILE_BASE64
DEVELOPER_ID_P12_BASE64
DEVELOPER_ID_P12_PASSWORD
DEVELOPER_ID_PROVISIONING_PROFILE_BASE64
HOMEBREW_TAP_DEPLOY_KEY
LENS_PLUGINS_DEPLOY_KEY
LENS_UPDATES_DEPLOY_KEY
SENTRY_AUTH_TOKEN
SPARKLE_ED_PRIVATE_KEY
```

and these variables:

```text
LENS_AMPLITUDE_API_KEY
LENS_SENTRY_DSN
LENS_SUPABASE_PUBLISHABLE_KEY
LENS_SUPABASE_URL
SENTRY_ORG
SENTRY_PROJECT
```

Without the Homebrew and plugin keys, or without the Sentry token, the release
still publishes and skips those parts.

`workflow_dispatch` can build an existing tag without publishing by leaving
`publish` disabled. This still signs, notarizes, and uploads the DMG as a
workflow artifact, kept for one day. A publishing run uploads no artifact: its
DMG goes to `WhiteHyun/lens-updates`. If a tag's run fails before publishing,
fix the cause on `main` and run the workflow by hand from `main` with that tag
and `publish` enabled; the tag stays where it is.

To test the update flow in a Debug build, run with `LENS_SPARKLE=1`. `LENS_UPDATE_NOTICE=available|ready` previews a notice without installing anything.

## One-Time Setup

1. Enable GitHub Pages for `WhiteHyun/lens-updates` from the `main` branch root.
2. Keep the repository public, because Sparkle update checks and downloads must
   be readable without GitHub authentication.
3. Keep the private EdDSA key in Keychain under the Sparkle account
   `com.whitehyun.Lens`. Export the same key into the `SPARKLE_ED_PRIVATE_KEY`
   release secret. The matching public key is committed through `SUPublicEDKey`
   in the Lens app build settings.
4. Generate a Developer ID provisioning profile whenever the Lens App ID
   capabilities or Developer ID certificate change. Use the `Refresh Developer
   ID Profile` workflow when the App Store Connect API key can manage profiles;
   otherwise download it from Certificates, Identifiers & Profiles. Verify that
   it authorizes CloudKit and production push notifications, then base64-encode
   the `.provisionprofile` and store it as
   `DEVELOPER_ID_PROVISIONING_PROFILE_BASE64` in the `release` environment.

## CloudKit schema

Deploy again before releasing a build that adds a synchronized table or a column
to one. Until then **every** record of that type the build saves fails to sync,
not only those that use the new column: SQLiteData writes a column's modification
time even when the column is empty (`CKRecord.removeValue`).

The schema is written from the code, not by running the app, so a column that
is nil in every test record isn't left out:

1. Save a CloudKit management token (CloudKit Console › Tokens & Keys; a short
   expiry is enough) and export the development schema:

   ```bash
   xcrun cktool save-token
   xcrun cktool export-schema \
     --team-id <team-id> \
     --container-id iCloud.com.whitehyun.Lens \
     --environment development \
     --output-file /tmp/lens-development.ckdb
   ```

2. Compare it with the synced tables and write what it lacks:

   ```bash
   scripts/cloudkit-schema.py /tmp/lens-development.ckdb --write /tmp/lens-new.ckdb
   ```

   The script reads `PersonalSyncEngine.syncedTableNames` and the `@Table`
   structs, and works out the fields SQLiteData's sync engine writes for each
   column: text, UUIDs, integers, booleans and doubles as encrypted values, a
   blob as an asset with an encrypted `_hash` beside it, and an encrypted
   modification time for the record and for every column. It stops on a column
   type it doesn't know and on a field whose deployed type differs.

3. Validate the new file and import it into development:

   ```bash
   xcrun cktool validate-schema \
     --team-id <team-id> --container-id iCloud.com.whitehyun.Lens \
     --environment development --file /tmp/lens-new.ckdb
   xcrun cktool import-schema \
     --team-id <team-id> --container-id iCloud.com.whitehyun.Lens \
     --environment development --validate --file /tmp/lens-new.ckdb
   ```

4. In CloudKit Console, open **Deploy Schema Changes…** and check that the
   changes are the ones the script listed, with nothing removed, then deploy.

5. Export production and run the script on it: it prints `ok` when every
   synced type and field is there. Capture, Map Local binding, local
   provenance, migration-marker and legacy-cleanup tables must not appear.

   ```bash
   xcrun cktool export-schema \
     --team-id <team-id> --container-id iCloud.com.whitehyun.Lens \
     --environment production --output-file /tmp/lens-production.ckdb
   scripts/cloudkit-schema.py /tmp/lens-production.ckdb
   ```
