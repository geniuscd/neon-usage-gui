<p align="center"><img src="docs/icon.png" width="96" alt=""></p>

# Neon Usage

Neon consumption and estimated cost per project, across **every organization you
belong to**, in one place: a native Mac app and a command-line tool. Neon's own
console shows this one organization at a time.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
  <img src="docs/screenshot-light.png" alt="The Neon Usage dashboard: cost tiles, a trend line per project, ranked bars and a projects table.">
</picture>

<sub>The screenshots show the built-in sample data, not a real account.</sub>

- Estimated cost, compute, storage, egress and branch-hours for each project
- A trend line per project, ranked bars and a sortable table
- Ranges from the last 24 hours to the last 12 months
- Editable prices, auto-refresh, and a choice of which organizations to include
- A CLI with table and `--json` output for scripts

Not affiliated with Neon. Costs are estimates, not invoices.

## Install

Requires macOS 15 or later, on Apple silicon or Intel.

1. Download `NeonUsage-<version>-macos.zip` from the
   [latest release](https://github.com/geniuscd/neon-usage-gui/releases/latest).
2. Unzip it and move **Neon Usage** to your Applications folder.
3. Open it.

> [!NOTE]
> Releases that are not yet notarized by Apple are blocked the first time you open
> them. Open the app once, dismiss the warning, then go to **System Settings ›
> Privacy & Security** and click **Open Anyway**. This is needed only once. The
> release notes say whether a build is notarized.

The command-line tool is a separate download, `neon-usage-<version>-macos.zip`:

```bash
unzip neon-usage-*-macos.zip
xattr -d com.apple.quarantine neon-usage 2>/dev/null   # only for builds that are not notarized
sudo mkdir -p /usr/local/bin && sudo mv neon-usage /usr/local/bin/
neon-usage --version
```

`SHA256SUMS.txt` in each release lets you check a download with
`shasum -a 256 -c SHA256SUMS.txt`.

## Sign in

The first launch asks how to connect. Either works:

- **Paste a Neon API key.** Create one under
  [Account settings › API keys](https://console.neon.tech/app/settings/api-keys).
  The app checks it with Neon and stores it in your macOS Keychain.
- **Use the Neon CLI's sign-in.** If you already use the official `neon` CLI
  (`npm install -g neon`, then `neon login`), the app finds it and sends its
  requests through `neon api`. No key is stored by this app.

To look around first, choose **Look Around with Sample Data** on the welcome screen.

Use a **personal** API key or the CLI session. An organization-scoped key cannot
list your other organizations, so it is rejected with an explanation.

When several credentials are available they are tried in this order, which you can
change in **Settings › Account**:

1. the `NEON_API_KEY` environment variable;
2. the API key in the Keychain;
3. the `neon` CLI session.

Consumption data is provided by Neon for organizations on a paid plan. Free-plan
organizations are listed, with a note that Neon has no data for them.

## Privacy

- The API key lives only in the macOS Keychain (service `neon-usage`). It is never
  written to a file or a log. The app and the CLI share it, so macOS may ask once
  whether the other one may read it.
- Requests go only to `console.neon.tech`, or to the `neon` CLI on your Mac.
  There is no telemetry and no other server.
- Settings (range, excluded organizations, prices) are stored in
  `~/Library/Application Support/NeonUsage/settings.json`.

## Command line

```bash
neon-usage                         # this month so far, every organization
neon-usage --last 7d               # also 24h, 4w, 3mo
neon-usage --month 2026-11
neon-usage --from 2026-12-01 --to 2026-12-15 --granularity daily
neon-usage --org "My Org" --sort compute
neon-usage --json | jq '.organizations[].projects[] | {name, cost: .estimated_cost_usd.total}'
neon-usage orgs                    # organizations and whether Neon provides data for them
neon-usage auth status             # which credential is in use
neon-usage auth set-key            # save an API key to the Keychain (hidden prompt)
neon-usage auth clear-key
```

The exit code is 1 when an organization failed to load. Free-plan organizations
are reported as skipped, not as failures.

## What the numbers mean

Usage comes from Neon's `GET /consumption_history/v2/projects`, once per
organization. Cost is an **estimate** from Neon's published rates, using the
conversions in Neon's "Usage and cost calculations" documentation:

| Metric | Conversion | Launch | Scale |
| --- | --- | --- | --- |
| Compute | CU-seconds ÷ 3600 | $0.106 / CU-hour | $0.222 / CU-hour |
| Storage (root + child) | byte-months ÷ 10⁹ | $0.35 / GB-month | $0.35 / GB-month |
| Instant restore | byte-months ÷ 10⁹ | $0.20 / GB-month | $0.20 / GB-month |
| Snapshots | byte-months ÷ 10⁹ | $0.09 / GB-month | $0.09 / GB-month |
| Public egress | bytes ÷ 10⁹, first 500 GB per project per month free | $0.09 / GB | $0.09 / GB |
| Private egress | bytes ÷ 10⁹ | not offered | $0.01 / GB |
| Extra branches | child-branch-hours above 9 (Launch) or 24 (Scale) per hour, ÷ 744 | $1.50 / branch-month | $1.50 / branch-month |

Rates were read from neon.com on 2026-12-31. When Neon changes them, edit them in
**Settings › Pricing**.

Known limits of the estimate:

- It has not been reconciled against a Neon invoice. Treat it as a guide.
- Allowances are applied only to the usage inside the selected range, so a range
  that starts mid-month can understate egress overage.
- Neon notes that daily and monthly buckets can slightly understate billable
  branch-hours compared with the invoice.
- Plans without public rates (Enterprise, custom) are shown without a cost.
- Neon keeps hourly data for 168 hours, daily for 60 days and monthly for a year,
  and refreshes it about every 15 minutes.

## Build from source

Requires a Swift 6 toolchain. It is developed with Xcode 26; older Xcode versions are untested.

```bash
git clone https://github.com/geniuscd/neon-usage-gui.git
cd neon-usage-gui
swift test                 # unit tests
./scripts/make-app.sh      # universal release build into dist/
open "dist/Neon Usage.app"
```

During development: `swift run neon-usage` and `swift run NeonUsageApp`.

```
Sources/NeonUsageCore/   API client, auth, cross-organization fetch, pricing, dashboard data
Sources/neon-usage/      CLI
Sources/NeonUsageApp/    SwiftUI app
Tests/NeonUsageCoreTests/
scripts/make-app.sh      builds, signs and zips the app and the CLI
scripts/make-icon.swift  draws the app icon
```

The app can render itself to a PNG without opening a window, which is how the UI
is checked from a terminal and how the screenshots above are made:

```bash
swift run NeonUsageApp --snapshot docs/screenshot-light.png --demo --size 1240x1260
swift run NeonUsageApp --snapshot /tmp/dash.png --dark --measure compute --range last7Days
```

## Releasing

1. Set the version in `Sources/NeonUsageCore/Version.swift`.
2. Run `swift test`, then `./scripts/make-app.sh`.
3. Publish the three files it prints:

   ```bash
   gh release create v0.1.0 dist/NeonUsage-0.1.0-macos.zip \
     dist/neon-usage-0.1.0-macos.zip dist/SHA256SUMS.txt --title "Neon Usage 0.1.0"
   ```

By default the build is ad-hoc signed, so people who download it have to approve
it once (see [Install](#install)). To ship a build that opens without that step,
sign it with a Developer ID certificate and have Apple notarize it. Both need a
paid Apple Developer Program membership.

```bash
# Once: find the certificate's exact name, and save notarization credentials.
security find-identity -v -p codesigning
xcrun notarytool store-credentials neon-usage-notary \
  --apple-id "you@example.com" --team-id "TEAMID"    # asks for an app-specific password

# Every release:
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="neon-usage-notary" \
./scripts/make-app.sh

spctl --assess --type execute -vv "dist/Neon Usage.app"   # expect: source=Notarized Developer ID
```

The notarization branch of the script follows Apple's documentation but has not
been run yet with a real certificate.

## License

[MIT](LICENSE) © 2026 Charles Daccache
