#!/usr/bin/env bash
# Takes PR screenshots of the Debug-only screenshot harness (`ScreenshotHarness` in
# LoreApp/LoreApp.swift): launches the app once per screen with `-LoreShotScreen <name>` on an
# iPhone simulator and saves a PNG of each. Made-up data only: the harness never signs in and
# makes no network calls. Used by .github/workflows/screenshots.yml (see docs/ci.md).
#
# Usage:
#   scripts/ci-screenshots.sh <path/to/LoreApp.app> <output dir>
#
# Optional environment:
#   SCREENS="who who-search"   only these screens (default: every harness screen, below)
#   SIZES="large accessibility-extra-large"
#                              Dynamic Type sizes, one subfolder each (simctl content_size names;
#                              the default shoots standard text and the XL accessibility size)
#   SIM_NAME="Lore Shots iPhone"  simulator to create/reuse

set -euo pipefail

APP="${1:?path to LoreApp.app}"
OUT="${2:?output directory}"
# DEVICE="iPhone 17 Pro Max": take the shots on that simulator model instead (App Store 6.9"
# screenshots are 1320 x 2868, from an iPhone 17 Pro Max or 16 Pro Max). It gets its own simulator.
DEVICE="${DEVICE:-}"
if [[ -n "$DEVICE" ]]; then
  SIM_NAME="${SIM_NAME:-Lore Shots $DEVICE}"
else
  SIM_NAME="${SIM_NAME:-Lore Shots iPhone}"
fi
SIZES="${SIZES:-large accessibility-extra-large}"

# Every harness screen, in an order that works: log-reopen puts back the draft log-draft saved.
DEFAULT_SCREENS="log-draft log-reopen log-discard log-keep-editing log-discard-reopen log-empty
log-empty-close log-discard-close tap-targets tap-targets-plain who who-search who-add who-selected
who-contacts who-faster who-faster-dark who-invite-batch autodraft-card autodraft-photo-ask autodraft-fallback autodraft-log
autodraft-changed autodraft-yes autodraft-no autodraft-photos-denied autodraft-photos-limited
overlap-settings overlap-settings-failed
login-failed signup-after-failed-login age-gate-signup age-gate-ask-again age-gate-confirm
age-gate-under-18 feed-card place-callout follow-requests unfollow-confirm
share-editor feed-card-end share-editor-end feed-card-dark place-callout-dark
follow-requests-dark unfollow-confirm-dark share-editor-dark feed-card-end-dark share-editor-end-dark
whats-new whats-new-dark whats-new-end
share-editor-mid share-editor-mid-dark share-card-reveal share-card-reveal-0 share-card-reveal-1
share-card-reveal-2 share-card-reveal-locked engage-feed-core engage-feed engage-were-you-out
engage-stayed-in engage-stayed-in-done engage-suggested engage-suggested-all engage-last-night
nav-feed nav-activity lists lists-all lists-empty lists-bars-only
profile-v2-people profile-v2-nights profile-v2-gallery profile-v2-friend
shelf-own shelf-own-dark shelf-own-hidden shelf-own-card shelf-friend shelf-friend-dark
people-web-8 people-web-40 people-list people-list-empty people-web-friend people-web-xl
friend-extras friend-extras-dark friend-extras-many friend-extras-mutuals friend-extras-mutuals-dark
friend-extras-top friend-extras-top-dark friend-extras-none
people-web-follows
settings settings-privacy settings-data-privacy settings-trends settings-trends-off explore explore-half
explore-highlights explore-highlights-dark explore-neighbourhood-focus explore-neighbourhood-focus-dark
explore-sheet-up explore-new-here explore-new-here-dark explore-first-run
report-form report-sending report-failed report-sent
report-block-confirm report-block-failed activity-requests activity-requests-many activity-search
feed-own feed-own-night feed-own-first-run feed-own-first-run-night import-card import-card-dark
signed-photos-nights signed-photos-sharecard
import-card-open import-card-open-dark import-card-end import-card-open-end import-card-photos
import-card-photos-off import-card-search import-sources import-sources-end
forgot-password forgot-password-sent new-password new-password-link-retry new-password-link-expired
feed-quiet feed-quiet-own empty-profile-nights empty-profile-gallery empty-profile-gallery-solo
empty-activity empty-contacts-none empty-contacts-off
share-end share-end-dark profile-v2-nights-untagged night-page-solo
added-night added-night-dark added-night-noshots signup-first-launch signup-invited signup-invited-dark
stop-search-map stop-search-map-dark
week-mon-feed-dark week-mon-feed-quiet-dark week-mon-explore-dark week-mon-trending-dark week-thu-feed-dark
week-thu-explore-dark week-thu-ideas-dark week-sat-feed-dark week-sat-explore-dark week-sat-tonight-dark
week-sat-plan-dark week-sat-send-dark week-thu-send-dark week-sat-caught-up-dark week-mon-story-row-dark
week-mon-feed week-mon-explore week-sat-explore week-sat-send week-sat-memory"
SCREENS="${SCREENS:-$DEFAULT_SCREENS}"

BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$APP/Info.plist")

# 1. The simulator: reuse one with this name, else create it (newest iOS runtime, a recent iPhone).
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
name = sys.argv[1]
for ds in json.load(sys.stdin)["devices"].values():
    for d in ds:
        if d["name"] == name:
            print(d["udid"]); sys.exit()' "$SIM_NAME")
if [[ -z "$UDID" ]]; then
  DEVICE_TYPE=$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
types = {t["name"]: t["identifier"] for t in json.load(sys.stdin)["devicetypes"]}
wanted = sys.argv[1]
names = (wanted,) if wanted else ("iPhone 17", "iPhone 16", "iPhone 17 Pro", "iPhone 16 Pro", "iPhone 15")
for name in names:
    if name in types:
        print(types[name]); break
else:
    sys.exit("no simulator device type found for: " + ", ".join(names))' "$DEVICE")
  RUNTIME=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
if not rs:
    sys.exit("no iOS simulator runtime installed")
rs.sort(key=lambda r: tuple(int(p) for p in r["version"].split(".")))
print(rs[-1]["identifier"])')
  UDID=$(xcrun simctl create "$SIM_NAME" "$DEVICE_TYPE" "$RUNTIME")
fi
echo "Simulator: $SIM_NAME ($UDID)"

xcrun simctl bootstatus "$UDID" -b
# A clean, fixed status bar so screenshots only differ where the app does.
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active \
  --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
xcrun simctl install "$UDID" "$APP"

# The harness's scripted taps finish within 4.5 s on the log-* screens; leave room for the sheet
# animations. Other screens are static. The rank-* screens aren't in the default list: run them
# by hand (Actions > Screenshots > Run workflow, with their names in "screens").
wait_for() {
  case "$1" in
    log-*) echo 8 ;;
    # Map tiles; and Settings screens that push one or two screens after they appear.
    explore*|settings-*) echo 6 ;;
    # Map tiles come over the network.
    import-*) echo 8 ;;
    stop-search-map*) echo 6 ;;
    # feed-own*-night scrolls to your night 1 s after the feed lays out.
    feed-own*) echo 6 ;;
    # rank-*: the made-up nights load, then the page scrolls 1.5 s later.
    rank-*) echo 7 ;;
    # The week's rhythm: photos from disk, map tiles, and a scroll 0.6 to 0.8 s after it lays out.
    week-*) echo 6 ;;
    *) echo 4 ;;
  esac
}

shoot() {
  local screen="$1" file="$2"
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE_ID" -LoreShotScreen "$screen" >/dev/null
  sleep "$(wait_for "$screen")"
  xcrun simctl io "$UDID" screenshot --type=png "$file" >/dev/null
}

# A first launch on a new simulator is slow; warm up so the first real shot isn't blank.
xcrun simctl launch "$UDID" "$BUNDLE_ID" -LoreShotScreen who >/dev/null
sleep 15

COUNT=0
for size in $SIZES; do
  mkdir -p "$OUT/$size"
  # Dynamic Type applies to apps launched after the change.
  xcrun simctl ui "$UDID" content_size "$size"
  n=0
  for screen in $SCREENS; do
    n=$((n + 1))
    file=$(printf "%s/%s/%02d-%s.png" "$OUT" "$size" "$n" "$screen")
    shoot "$screen" "$file"
    echo "  $file"
    COUNT=$((COUNT + 1))
  done
done
xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
xcrun simctl ui "$UDID" content_size large || true

echo "Took $COUNT screenshots in $OUT"
