<p align="center"><img src="docs/icon.png" width="96" alt=""></p>

<h1 align="center">Neon Usage</h1>

<p align="center">
  See what every <a href="https://neon.com">Neon</a> project costs you, across <b>all</b> your organizations, in one window.<br>
  A native Mac app and a command-line tool. Free and open source.
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/dashboard-dark.png">
  <img src="docs/dashboard-light.png" alt="The Neon Usage dashboard: a tile per measure, a trend line per project with a tooltip, the cost of every project beside it, and the full table below.">
</picture>

<p align="center"><sub>Every screenshot on this page shows the built-in sample data, not a real account.</sub></p>

## Why

The Neon Console shows consumption one organization at a time. If your projects
are spread over several organizations, finding the one that is driving the bill
means opening each organization in turn.

Neon Usage asks the Neon API for every organization you belong to and puts the
answers side by side.

- **One total** for the period, with compute, storage and the rest broken out.
- **A line per project** over time, so a jump after a deploy is easy to spot.
- **A ranking** of projects by cost, compute, storage, egress or branch-hours.
- **A table** of every project with every number, sortable by any column.
- **Any range** from the last 24 hours to the last 12 months.
- **Several accounts**: keep your work, client and personal Neon logins side by
  side and switch between them.
- **A command-line tool** with the same numbers as a table or as JSON.

This is an independent community project. It is not made or endorsed by Neon,
and its costs are estimates, not invoices.

## Screenshots

| Accounts | First launch |
| --- | --- |
| <img src="docs/accounts.png" alt="The accounts window: the app icon and shortcuts on the left, a searchable list of three saved accounts on the right."> | <img src="docs/first-launch.png" alt="The accounts window on first launch: no accounts yet, with an Add Account button."> |

<img src="docs/organization.png" alt="The dashboard filtered to one organization, showing storage per project over 30 days.">

| Settings: General | Settings: Accounts | Settings: Pricing |
| --- | --- | --- |
| <img src="docs/settings-general.png" alt="General settings: default range, auto-refresh and which organizations to include."> | <img src="docs/settings-account.png" alt="Accounts settings: the saved accounts and whether to open the last one at launch."> | <img src="docs/settings-pricing.png" alt="Pricing settings: editable rates per plan."> |

## Install the app

Requires macOS 15 or later, on Apple silicon or Intel.

1. Download `NeonUsage-<version>-macos.zip` from the
   [latest release](https://github.com/geniuscd/neon-usage-gui/releases/latest).
2. Unzip it and move **Neon Usage** to your Applications folder.
3. Open it.

From version 0.3.1 on, releases are signed with a Developer ID and notarized by
Apple, so the app opens without a warning.

> [!NOTE]
> Versions 0.3.0 and earlier, and builds you make yourself, are not notarized and
> are blocked the first time you open them. Open the app once, dismiss the
> warning, then go to **System Settings › Privacy & Security** and click **Open
> Anyway**. This is needed only once.

`SHA256SUMS.txt` in each release lets you check a download with
`shasum -a 256 -c SHA256SUMS.txt`.

## Accounts

Neon Usage starts in a small window that lists your accounts. An account is one
way of signing in to Neon, saved under a name of your choice. In that window you
can:

- **Open** an account to see its usage: double-click it, or select it and press
  <kbd>Return</kbd>. The dashboard opens in its own window;
- **Add** another one with the **+** button, as many as you need;
- **Rename** or **delete** one, with the buttons under the list or a right-click;
- **Search** the list with <kbd>⌘F</kbd>.

There are two kinds of account:

- **API key.** Create a key under
  [Account settings › API keys](https://console.neon.tech/app/settings/api-keys)
  and paste it. The app checks it with Neon, then stores it in your macOS
  Keychain. Each account has its own Keychain entry.
- **Neon CLI.** If you use the official `neon` CLI (`npm install -g neon`, then
  `neon login`), the app can use that sign-in and stores no key at all. The CLI
  keeps several sign-ins as *profiles*: run `neon profile create work` to add
  one, and each profile can be its own account here.

An account is only saved once its credential has worked, so a mistyped key never
reaches the list. Deleting an API key account removes its key from the Keychain;
the key itself stays valid at Neon until you revoke it in the Neon Console.
Deleting a Neon CLI account leaves the CLI signed in.

Use a **personal** API key or the CLI. An organization-scoped key cannot list
your other organizations, so it is rejected with an explanation.

Once an account is open, the account menu in the toolbar switches to another one
or returns to the accounts window. To skip that window at launch, turn on
**Settings › Accounts › Open the last used account at launch**.

Not ready to connect an account? Click **Sample Data** in the accounts window, or
start the app with `open -a "Neon Usage" --args --demo`.

Neon provides consumption data for organizations on a paid plan. Free-plan
organizations are still listed, with a note that Neon has no data for them.

## Using the app

- **Account menu** (toolbar): switch account, or go back to the accounts window.
- **Sidebar**: pick *All organizations* or a single one. Each organization shows
  its plan and what it cost over the range.
- **Range menu** (top right): last 24 hours, 7 days, 30 days, this month, last
  month or the last 12 months.
- **Tiles**: the totals for estimated cost, compute, storage, public egress and
  child branches. Click a tile to chart that measure.
- **Trend chart**: move the pointer over it to read every project's value for
  that day or hour. The dotted end of a line is the day or hour still in
  progress.
- **Cost by project**: beside the chart, every project with its estimated cost,
  ranked by the measure you picked. The dots are the line colours; point at a
  project to bring its line forward.
- **All figures**: the full table under the chart. Click a column heading to
  sort; click again to reverse.

| Shortcut | Action |
| --- | --- |
| <kbd>⌘R</kbd> | Refresh from Neon |
| <kbd>⌘1</kbd> to <kbd>⌘5</kbd> | Switch the measure |
| <kbd>⇧⌘A</kbd> | Back to the accounts window |
| <kbd>⌘F</kbd> | Search the accounts (accounts window) |
| <kbd>⌘,</kbd> | Settings |

**Settings** has three panes: *General* (the range shown at launch, automatic
refresh, the menu bar icon, which organizations to include), *Accounts* (add,
rename or delete accounts, and whether to open the last one at launch) and
*Pricing* (the rate of every plan, editable).

### Menu bar

Neon Usage also sits in the menu bar. Beside its icon it shows the estimated
cost of the open account over the selected range. Its menu lists:

- the total, then each organization with its cost; choose one to open the
  dashboard on it;
- the five most expensive projects;
- **Open Dashboard**, **Refresh**, **Accounts…**, **Settings…** and **Quit**.

With no account open, the menu offers your saved accounts and the sample data.

The app keeps running in the menu bar after you close its windows, so with
automatic refresh on, the figure stays current. Quit it from the menu or with
<kbd>⌘Q</kbd>. Under **Settings › General › Menu bar** you can hide the cost, or
remove the icon altogether; closing the last window then quits the app as usual.

## Command-line tool

The same numbers are available in a terminal as `neon-usage`. It is a separate
download, `neon-usage-<version>-macos.zip`, from the
[latest release](https://github.com/geniuscd/neon-usage-gui/releases/latest):

```bash
unzip neon-usage-*-macos.zip
xattr -d com.apple.quarantine neon-usage 2>/dev/null   # only for builds that are not notarized
sudo mkdir -p /usr/local/bin && sudo mv neon-usage /usr/local/bin/
neon-usage --version
```

It shares the app's accounts and settings. Try it without an account with
`neon-usage --demo`, which prints the sample data:

```text
Neon usage by project  2026-12-01 00:00 → 2027-01-01 00:00 UTC · daily

PROJECT           PLAN       COMPUTE     STORAGE     RESTORE   EGRESS  BRANCH-H  EST. COST
────────────────  ──────  ──────────  ──────────  ──────────  ───────  ────────  ─────────
Acme Labs  ·  launch  ·  org-demo-acme
  storefront-api  launch    526 CU-h  7.45 GB-mo   243 MB-mo   270 GB   4,376 h     $58.37
  analytics       launch    343 CU-h  21.2 GB-mo   823 MB-mo  43.3 GB   1,459 h     $43.90
  auth-service    launch    144 CU-h  1.08 GB-mo  35.3 MB-mo  12.0 GB   2,188 h     $15.65
  staging         launch   32.7 CU-h  5.78 GB-mo  82.3 MB-mo  2.97 GB   8,752 h      $9.86
  docs-search     launch   10.7 CU-h   294 MB-mo  11.8 MB-mo  1.52 GB     729 h      $1.24
  subtotal                1,056 CU-h  35.8 GB-mo  1.20 GB-mo   330 GB  17,504 h    $129.02
Northwind  ·  scale  ·  org-demo-northwind
  warehouse       scale     194 CU-h  39.4 GB-mo  1.49 GB-mo  94.1 GB   2,917 h     $57.22
  reporting       scale    87.8 CU-h  4.61 GB-mo   173 MB-mo  27.9 GB     729 h     $21.14
  subtotal                  282 CU-h  44.0 GB-mo  1.66 GB-mo   122 GB   3,646 h     $78.36
TOTAL                     1,338 CU-h  79.8 GB-mo  2.86 GB-mo   452 GB  21,150 h    $207.38

skipped Side Projects (free, 2 projects): This endpoint is not available. It is included with Launch plans and above.
Cost is an estimate from published plan rates; allowances apply only to usage inside this range.
```

### Commands

```bash
neon-usage                         # this month so far, every organization
neon-usage --last 7d               # also 24h, 4w, 3mo
neon-usage --month 2026-11         # one calendar month
neon-usage --from 2026-12-01 --to 2026-12-15 --granularity daily
neon-usage --org "My Org" --sort compute
neon-usage --all                   # also list projects with no usage
neon-usage --json                  # everything, with the per-day series

neon-usage orgs                    # your organizations, and whether Neon has data for them
```

Accounts are managed with `neon-usage accounts`:

```bash
neon-usage accounts                # list them, and show what is in use right now
neon-usage accounts add work       # add an API key account (hidden prompt, or piped on stdin)
neon-usage accounts add home --cli # add the neon CLI's sign-in (--profile <name> for another profile)
neon-usage accounts use work       # make it the current account
neon-usage accounts remove home    # delete it
neon-usage --account work --last 7d
```

Without `--account`, a command signs in with the first of these that exists:
the `NEON_API_KEY` environment variable, the current account, the first saved
account, and, when no account was ever saved, the `neon` CLI's own sign-in. So
with the Neon CLI signed in, `neon-usage` works with no setup at all.

| Option | Meaning |
| --- | --- |
| `--last <duration>` | Look back from now: `24h`, `7d`, `4w`, `3mo` |
| `--from <date>`, `--to <date>` | An explicit range, as `2026-12-01` or a full ISO 8601 time (UTC) |
| `--month <yyyy-mm>` | One whole calendar month |
| `--granularity <g>` | `hourly`, `daily` or `monthly`. Chosen from the range when omitted |
| `--org <name or id>` | Only this organization. Repeat it for several |
| `--account <name>` | Sign in with this saved account |
| `--sort <key>` | `cost` (default), `compute`, `storage`, `egress` or `name` |
| `--all` | Include projects with no usage in the range |
| `--json` | Machine-readable output, for scripts |
| `--demo` | Sample data instead of your account |

`--json` suits scripts and dashboards:

```bash
neon-usage --json | jq '.organizations[].projects[] | {name, cost: .estimated_cost_usd.total}'
```

The exit code is 1 when an organization failed to load. Free-plan organizations
are reported as skipped, not as failures. `neon-usage help <command>` describes
each command.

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

## Privacy

- API keys live only in the macOS Keychain (service `neon-usage`, one entry per
  account). They are never written to a file or a log. The app and the CLI share
  them, so macOS may ask once whether the other one may read a key.
- Requests go only to `console.neon.tech`, or to the `neon` CLI on your Mac.
  There is no telemetry and no other server.
- Settings (the names of your accounts, range, excluded organizations, prices)
  are stored in `~/Library/Application Support/NeonUsage/settings.json`. That
  file holds no secrets.

## Build from source

Requires Xcode 27 or later (Swift 6.4). The app is built against the macOS 27 SDK
and runs on macOS 15 and later.

```bash
git clone https://github.com/geniuscd/neon-usage-gui.git
cd neon-usage-gui
swift test                 # unit tests
./scripts/make-app.sh      # universal release build into dist/
open "dist/Neon Usage.app"
```

During development: `swift run neon-usage` and `swift run NeonUsageApp`, or open
`Package.swift` in Xcode, where the views have previews backed by the sample data.

```
Sources/NeonUsageCore/        API client, auth, cross-organization fetch, pricing, sample data
Sources/neon-usage/           the command-line tool
Sources/NeonUsageApp/         the SwiftUI app
Tests/NeonUsageCoreTests/
scripts/make-app.sh           builds, signs and zips the app and the CLI
scripts/make-screenshots.sh   renders the images in docs/ from the sample data
scripts/make-icon.swift       draws the app icon
```

The app can render itself to a PNG without opening a window. That is how the UI
is checked from a terminal, and how the screenshots on this page are made:

```bash
./scripts/make-screenshots.sh
swift run NeonUsageApp --snapshot /tmp/dash.png --demo --dark --measure compute --hover 0.5
```

The SwiftUI code was reviewed with the
[SwiftUI Agent Skill](https://github.com/AvdLee/SwiftUI-Agent-Skill). If you use a
coding agent, `npx skills install` restores it from `skills-lock.json`.

## Releasing

1. Set the version in `Sources/NeonUsageCore/Version.swift`.
2. Run `swift test`, then `./scripts/make-app.sh`.
3. Publish the three files it prints:

   ```bash
   gh release create v0.3.1 dist/NeonUsage-0.3.1-macos.zip \
     dist/neon-usage-0.3.1-macos.zip dist/SHA256SUMS.txt --title "Neon Usage 0.3.1"
   ```

By default the build is ad-hoc signed, so people who download it have to approve
it once (see [Install the app](#install-the-app)). To ship a build that opens
without that step, sign it with a Developer ID certificate and have Apple notarize
it. Both need a paid Apple Developer Program membership.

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

The script stops if Apple rejects a submission, and prints the command that shows
the reasons.

## Credits

- **[Neon](https://neon.com)** makes the serverless Postgres platform this tool
  reports on. Every number shown comes from the
  [Neon API](https://api-docs.neon.tech), the rates come from Neon's
  [pricing page](https://neon.com/pricing) and documentation, and the keyless
  sign-in is the work of the official
  [Neon CLI](https://www.npmjs.com/package/neon). Thank you to the Neon team for
  a well-documented public API that makes a tool like this possible.
- **[crafter-station/neon-cli](https://github.com/crafter-station/neon-cli)**
  showed that per-project consumption is pleasant to read in a terminal, and was
  the starting point for this project's idea. No code is shared with it.
- **[Swift Argument Parser](https://github.com/apple/swift-argument-parser)**,
  SwiftUI and Swift Charts, by Apple.
- **[SwiftUI Agent Skill](https://github.com/AvdLee/SwiftUI-Agent-Skill)** by
  Antoine van der Lee, used to review the app's SwiftUI code.

## License

[MIT](LICENSE) © 2026 Charles Daccache

Neon is a trademark of its owner. Neon Usage is an independent project and is not
affiliated with, sponsored by or endorsed by Neon.
