#!/bin/bash
# Renders the README screenshots into docs/ from the built-in sample data, so no real
# account, organization or project name can end up in them. No window is opened.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product NeonUsageApp
APP="$(swift build --show-bin-path)/NeonUsageApp"
# A scratch settings folder, so your own settings do not change what is rendered.
export NEON_USAGE_HOME="$(mktemp -d)"
trap 'rm -rf "$NEON_USAGE_HOME"' EXIT

shot() { "$APP" --snapshot "$@" --demo --scale 2; }

shot docs/dashboard-light.png --hover 0.55 --size 1240x1260
shot docs/dashboard-dark.png --dark --measure compute --range last7Days --hover 0.35 --size 1240x1260
shot docs/organization.png --scope "Acme Labs" --measure storage --range last30Days --size 1240x900
shot docs/accounts.png --view accounts
shot docs/first-launch.png --view first-launch
for pane in general account pricing; do
    shot "docs/settings-$pane.png" --view "$pane" --size 560x560
done
