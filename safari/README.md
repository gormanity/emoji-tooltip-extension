# Safari distribution

The release workflow supports two macOS distribution paths. Both archive the app
and extension with matching versions, include the complete extension build, and
verify signatures and resources. The deployment target is macOS 12 or newer.

- Tag releases use **Developer ID**, notarize with Apple, staple the ticket, and
  attach the resulting ZIP to GitHub Releases. Missing credentials or failed
  notarization fail the Safari job; there is no unsigned fallback.
- A manual **Release** workflow run with `safari_distribution=app-store-connect`
  exports a signed installer without publishing a release or contacting App Store Connect.
- New release tags also run the independent Mac App Store job when enabled.

The existing v0.3.5 Safari download predates this workflow and is not a signed,
notarized distribution. These changes take effect for subsequent builds.

## GitHub environment setup

Create `safari-developer-id` and `safari-app-store` environments in this repository.
Restrict deployment branches to `main` and tags to `v*`. Only trusted release
code should receive signing credentials. Use GitHub environment secrets, never
commit credentials or paste them in issues or logs.

Both environments need the variable `APPLE_TEAM_ID` and these secrets:

| Secret | Contents |
| --- | --- |
| `APPLE_CERTIFICATE_P12_BASE64` | Base64-encoded, password-protected PKCS#12 containing the appropriate certificate(s) and private key(s) |
| `APPLE_CERTIFICATE_PASSWORD` | Password for that PKCS#12 |

For `safari-developer-id`, export a **Developer ID Application** identity.
Add these secrets for a dedicated App Store Connect **team API key** with
Developer access:

| Secret | Contents |
| --- | --- |
| `APPLE_NOTARY_KEY_BASE64` | Base64-encoded downloaded `.p8` private key |
| `APPLE_NOTARY_KEY_ID` | Key ID from App Store Connect |
| `APPLE_NOTARY_ISSUER_ID` | Team issuer UUID from App Store Connect |

For `safari-app-store`, the PKCS#12 must include an **Apple Distribution** identity
and a **Mac Installer Distribution** identity (shown in Keychain as
`3rd Party Mac Developer Installer`). Register the following explicit identifiers
in the Apple developer account and create Mac App Store distribution profiles:

| Secret | Profile's bundle identifier |
| --- | --- |
| `APPLE_APP_PROFILE_BASE64` | `com.gormanity.emoji-revealer` |
| `APPLE_EXTENSION_PROFILE_BASE64` | `com.gormanity.emoji-revealer.Extension` |

Encode the downloaded `.provisionprofile` files as base64. Profiles must match
the team and distribution certificate. Create an App Store Connect app record
using the app identifier before uploading. The App Store path does not use the
notarization API key; Apple performs its own checks on store submissions.

## Automated App Store releases

Configure the [signing environment](https://github.com/gormanity/emoji-tooltip-extension/settings/environments)
with a dedicated App Store Connect team API key. Use the App Manager role for
review submission. Store its key ID, issuer UUID and base64-encoded private
`.p8` contents in `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_BASE64` respectively.
Keep the key separate from notarization credentials. Complete the app record,
agreements, privacy, export compliance and review information in App Store
Connect. Automation does not answer legal questions.

1. Test the manual export first. Download the signed package from workflow artifacts.
2. Set the [repository variable](https://github.com/gormanity/emoji-tooltip-extension/settings/variables/actions)
   `SAFARI_STORE_ENABLED=true` for new `vX.Y.Z` tag releases. By default the
   workflow uploads through Fastlane, waits up to 30 minutes for Apple's
   processing and verifies the matching macOS version and build. No review
   request is sent in this mode.
3. Set `SAFARI_STORE_MODE=submit` to additionally request App Review for that
   exact build. Apple controls approval. Configure release timing in App Store
   Connect. Use `upload` to return to upload only or disable the job by setting
   `SAFARI_STORE_ENABLED=false`.

For review mode, commit approved Fastlane metadata under
`fastlane/releases/1.2.3/metadata/en-US/` for version 1.2.3. Use
`release_notes.txt` for What's New and optionally `description.txt` for copy.
Optional screenshots belong under `fastlane/releases/1.2.3/screenshots/en-US/`.
Only supply approved assets. Missing directories skip the associated updates.
Prepare any required fields directly in App Store Connect if omitted. See
[Fastlane deliver](https://docs.fastlane.tools/actions/deliver/).

The build number comes from the Release workflow run number. Check that it
exceeds previous uploads before enabling. Existing GitHub releases skip the job.

Commit approved metadata, including release notes for updates, before tagging.
The workflow reads only the tagged files.

If an earlier macOS version is waiting for review, the new build can upload,
but submission stops. The workflow never withdraws a review or renames a
different draft. Wait for the previous version to be released or resolve the
conflict in App Store Connect. Then use **Re-run jobs** on the failed Safari
App Store job in the original Release run. Rerunning the entire workflow may
skip store jobs because the GitHub release already exists.

On a retry, the job can reuse the original run's exact version and build number.
It checks Apple's build ID before reporting an existing review as successful.
If an unrelated draft or partially completed submission remains, inspect it
in App Store Connect before retrying. A new binary requires a new release.
Run `ruby scripts/test_safari.rb` for offline checks.

GitHub imports certificates into a temporary keychain on a hosted macOS runner.
An `always()` cleanup step deletes the keychain, imported profiles, and temporary
credential files. Certificates and profiles need replacement when they expire.
Apple API keys can be revoked in App Store Connect.

## Local signed build

With Xcode and a Developer ID Application identity installed:

```sh
npm ci
APPLE_TEAM_ID=YOUR_TEAM_ID SAFARI_BUILD_NUMBER=1 npm run build:safari
```

The script prints the archive path under `/tmp`. Set `SAFARI_OUTPUT_DIR` to use a
specific output directory outside the repository. The resulting archive is
signed but is **not notarized** by this local command.

`MARKETING_VERSION` comes from `package.json`; the packaged manifest must match.
Both native targets receive the same build number. GitHub uses the Release
workflow's increasing `github.run_number`. For a replacement App Store upload,
start a new workflow run instead of rerunning an already uploaded build number.

For local App Store builds, also set `SAFARI_SIGNING_IDENTITY='Apple Distribution'`
and `SAFARI_APP_PROFILE` / `SAFARI_EXTENSION_PROFILE` to installed profile UUIDs.
The workflow contains the export options for producing the installer package.

## Release validation

Run `npm run check` and `npm run build:dev`. The Safari build additionally checks
every runtime file against `dist/chrome`, manifest file references, native and
manifest versions, the signing team, and nested signatures. Developer ID builds
require hardened runtime and a secure timestamp. Publication additionally requires
an accepted notarization result, successful stapling, and Gatekeeper assessment.

Before the first signed release, manually test the final notarized app with
Safari's **Allow unsigned extensions** off, including persistence after restarting
Safari. App Store export also needs a successful run with real distribution
profiles and certificates before it is considered validated.

References: [Apple Safari distribution](https://developer.apple.com/documentation/safariservices/distributing-your-safari-web-extension)
and [GitHub Xcode signing](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications).
