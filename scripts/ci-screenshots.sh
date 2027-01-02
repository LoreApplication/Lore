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
#   SCREENS="who who-search"   only these screens (default: every harness screen, below). Any name
#                              can end in @2, @3…: the same screen scrolled down that many pages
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
DEFAULT_SCREENS="log-draft log-draft-dark log-reopen log-discard log-keep-editing log-discard-reopen log-empty
log-empty-dark log-empty-close log-discard-close tap-targets tap-targets-plain who who-search who-add who-selected
who-contacts who-match who-contact-match who-contact-match-dark who-contacts-ask who-contacts-limited edit-night-people edit-night-people-dark edit-night-faces-dark edit-night-added-faces-dark edit-night-who-faces-dark who-page-faces-dark
night-only-me night-only-me-dark edit-only-me edit-only-me-dark
who-faster who-faster-dark who-invite-batch autodraft-card autodraft-photo-ask autodraft-log
autodraft-changed autodraft-yes autodraft-no autodraft-photos-denied autodraft-photos-limited
overlap-settings overlap-settings-failed
overlap-join-more-stops-dark overlap-join-more-stops-added-dark
login-failed signup-after-failed-login age-gate-signup age-gate-ask-again age-gate-confirm
age-gate-under-18 feed-card place-callout follow-requests unfollow-confirm
share-editor feed-card-end share-editor-end share-editor-link-end feed-card-dark place-callout-dark
followers followers-dark followers-remove followers-remove-dark followers-remove-private-dark followers-empty-dark followers-failed-dark
follow-requests-dark unfollow-confirm-dark share-editor-dark feed-card-end-dark share-editor-end-dark
whats-new whats-new-dark whats-new-end
share-editor-mid share-editor-mid-dark share-card-reveal share-card-reveal-0 share-card-reveal-1
share-card-reveal-2 share-card-reveal-locked engage-feed-core engage-feed engage-were-you-out
engage-suggested engage-suggested-all engage-last-night
nav-feed nav-activity nav-orbit-feed nav-orbit-feed-dark nav-orbit-you nav-orbit-you-dark nav-orbit-flip-dark lists lists-all lists-empty lists-bars-only
profile-v2-people profile-v2-nights profile-v2-gallery profile-v2-friend profile-v2-friend-dark profile-v2-friend-one profile-v2-friend-zero
profile-v2-leaderboard-dark profile-v2-city-rank-dark
profile-v2-bio-short-dark profile-v2-bio-long-dark profile-v2-bio-none-dark
profile-v2-friend-people profile-v2-friend-popup profile-v2-friend-popup-dark profile-v2-friend-popup-one
shelf-own shelf-own-dark shelf-own-hidden shelf-own-card shelf-own-plain shelf-own-plain-dark shelf-friend shelf-friend-dark
people-web-8 people-web-40 people-list people-list-empty people-web-friend people-web-xl
friend-extras friend-extras-dark friend-extras-many friend-extras-mutuals friend-extras-mutuals-dark
friend-extras-top friend-extras-top-dark friend-extras-none
people-web-follows people-web-private-card people-web-sam-card
web-tier-you-1 web-tier-you-2 web-tier-you-3 web-tier-you-4 web-tier-you-1-light
web-moment-table web-moment-orbit web-moment-sky web-moment-one web-moment-one-light web-moment-same
web-moment-new web-moment-solo web-import
settings settings-dark settings-privacy who-can-see who-can-see-dark who-can-see@2 who-can-see-private who-can-see-private-dark
nights-youre-on nights-youre-on-dark night-audience night-audience-dark
account-settings account-settings-dark account-settings-waiting account-settings-waiting-dark account-settings-apple account-settings-apple-dark
account-email account-email-dark account-email-sent account-email-sent-dark account-password account-password-dark
account-password-wrong account-password-wrong-dark account-password-done account-password-done-dark
account-username account-username-dark account-username-free account-username-free-dark account-username-taken account-username-taken-dark account-username-limit account-username-limit-dark
explore-friends explore-friends-dark explore-friends-up explore-friends-up-dark
explore-one-night explore-one-night-dark explore-big-night explore-big-night-dark explore-no-friends explore-no-friends-dark explore-no-friends-up explore-no-friends-up-dark
explore-neighbourhood-focus explore-neighbourhood-focus-dark explore-sheet-mid explore-sheet-mid-dark
explore-place explore-place-dark feed-picks feed-picks-dark
explore-try explore-try-dark explore-taller-night-dark explore-try-plan explore-try-plan-dark
report-form report-sending report-failed report-sent
comments-half comments-half-dark comments-full comments-full-dark comments-empty comments-empty-dark comments-sending-dark comments-failed comments-failed-dark
report-block-confirm report-block-failed activity-requests activity-requests-many activity-search
feed-own feed-own-night feed-own-first-run feed-own-first-run-night
signed-photos-nights signed-photos-sharecard
import-card-first import-card-first-dark import-card-open import-card-open-dark import-card-end import-card-open-end import-card-open-no-end import-card-open-end-dark import-card-photos
import-card-photos-off import-card-search import-one-page import-one-page-dark
import-one-page-added import-one-page-added-dark import-one-page-gap import-one-page-gap-dark import-sources import-sources-end
forgot-password forgot-password-sent new-password new-password-link-retry new-password-link-expired
feed-quiet feed-quiet-own empty-profile-nights empty-profile-gallery empty-profile-gallery-solo
empty-activity empty-contacts-none empty-contacts-off
share-end share-end-dark share-end-solo share-end-faces-dark profile-v2-nights-untagged night-page-solo
added-night added-night-dark added-night-noshots added-last-night added-last-night-dark
invited-night invited-night-dark invited-gut invited-gut-dark
side-photos-found side-photos-found-dark side-photos-ask side-photos-ask-dark side-photos-none side-photos-none-dark
night-take night-take-dark night-take-in night-take-in-dark night-takes-own night-takes-own-dark
signup-first-launch signup-invited signup-invited-dark
signup-apple signup-apple-dark signup-apple-form signup-apple-form-dark
stop-search-map stop-search-map-dark
night-card night-card-dark night-card-plain night-card-plain-dark
night night-dark night-friend night-friend-dark night-public night-public-dark night-gone night-gone-dark
night-page night-page-dark night-page-details night-page-details-dark lists-dark lists-rerank-dark lists-rerank-pick-dark
night-page-favorite night-page-favorite-dark night-page-split night-page-split-dark night-page-draws night-page-draws-dark
year-awards year-awards-dark year-awards-few year-awards-few-dark year-awards-image year-awards-image-dark
year-pack year-pack-dark year-pack-few year-pack-few-dark year-pack-open year-pack-open-dark year-pack-profile year-pack-profile-dark
lists-map lists-map-dark lists-ten-dark lists-ten-dark@2 lists-detail-empty-dark lists-detail-dark lists-add-places-dark lists-want-to-try lists-want-to-try-dark
place-photos place-photos-dark place-map place-map-dark place-new place-new-dark place-unknown place-unknown-dark place-venue place-venue-dark place-venue@2
feed-cards feed-cards-dark night-page-scrolled night-page-scrolled-dark profile-v2-nights-dark profile-v2-nights-pinned-dark activity-requests-dark
hof-reveal-ask hof-reveal-ask-dark hof-reveal-marked hof-reveal-marked-dark hof-reveal-full hof-reveal-full-dark hof-swap hof-swap-dark hof-night hof-night-dark
hof-profile hof-profile-dark hof-profile-friend hof-card hof-feed hof-feed-dark hof-orbs hof-orbs-dark
ambassador-welcome ambassador-welcome-dark ambassador-own ambassador-own-dark ambassador-friend ambassador-friend-dark ambassador-private ambassador-private-dark ambassador-seals ambassador-seals-dark
intro-stack intro-ranked intro-fold intro-faces intro-end intro-reduced
intro-stack-dark intro-ranked-dark intro-fold-dark intro-faces-dark intro-end-dark intro-reduced-dark
simple-start-photos simple-start-photos-dark simple-start-found simple-start-found-dark simple-start-last simple-start-last-dark simple-start-place simple-start-place-dark simple-start-rank simple-start-rank-dark simple-start-card simple-start-card-dark simple-start-friends simple-start-friends-dark simple-start-notify simple-start-notify-dark first-run-name first-run-name-dark first-run-name-photo first-run-name-photo-dark first-run-follow first-run-follow-dark first-run-follow-approved first-run-follow-approved-dark first-run-follow-unsaved first-run-follow-unsaved-dark
perm-people perm-people-later perm-people-found perm-people-all perm-people-limited
perm-places perm-places-later perm-notify perm-notify-on perm-notify-off
perm-people-dark perm-people-later-dark perm-people-found-dark perm-people-all-dark
perm-people-limited-dark perm-places-dark
perm-places-later-dark
perm-notify-dark perm-notify-on-dark perm-notify-off-dark
nudge-location nudge-location-off nudge-motion nudge-notifications nudge-always nudge-location-dark nudge-location-off-dark nudge-motion-dark nudge-notifications-dark nudge-always-dark
lognight-step-where lognight-step-where-dark lognight-step-who lognight-step-who-dark lognight-step-name lognight-step-name-dark
place-who-sheet place-who-sheet-dark place-who-sheet-just-you place-who-sheet-just-you-dark place-who-sheet-all place-who-sheet-all-dark
place-who-add place-who-add-dark place-who-night place-who-night-dark place-who-linked place-who-linked-dark place-who-linked-sheet place-who-linked-sheet-dark
lognight-sky-one lognight-sky-one-dark lognight-sky-full lognight-sky-full-dark lognight-sky-name lognight-sky-name-dark
lognight-first-dark lognight-first lognight-sun-dark lognight-stars-dark lognight-stops-dark lognight-evening-dark lognight-earlier-dark lognight-drag-dark lognight-time-dark lognight-time-drag-dark lognight-left-dark lognight-left-add-dark lognight-named-dark lognight-guess-dark lognight-add-dark lognight-nophotos-dark lognight-photos-dark lognight-photos-added-dark lognight-photos-empty-dark lognight-photos-off-dark lognight-gut-dark lognight-gut-guess-dark
lognight-showdown-dark lognight-faceoff-dark lognight-faceoff-plain-dark lognight-landed-dark lognight-landed-many-dark lognight-landed lognight-night-dark lognight-reveal-dark lognight-reveal-good-dark lognight-reveal-meh-dark lognight-reveal-first-dark lognight-reveal-many-dark lognight-reveal-reduce-dark lognight-end-dark lognight-stops lognight-drag lognight-time lognight-time-drag lognight-left lognight-left-add lognight-photos lognight-gut lognight-reveal lognight-end
rank-recap rank-recap-dark rank-recapimage rank-year rank-year@2 rank-year@3 rank-year-dark
rank-profile-top10 rank-board-top10 rank-board-top10-dark rank-reveal rank-reveal-dark
rank-gut rank-showdown rank-compare rank-night rank-night-dark
profile-v2-people@2 profile-v2-nights@2 profile-v2-nights@3 profile-v2-nights@4 shelf-own-plain@2 profile-v2-nights-untagged@2
profile-v2-nights-untagged@3 profile-v2-gallery@2 people-web-8@2 people-web-40@2 people-web-follows@2
people-web-friend@2 people-web-xl@2 people-web-xl@3 people-list@2 people-list-empty@2 shelf-own-hidden@2
empty-profile-gallery-solo@2 explore-friends-up@2 explore-friends-up@3 explore-friends-up@4 explore-no-friends-up@2 import-card-open@2
invite-who invite-who-dark invite-who-light invite-who-added invite-who-new invite-who-new-picked invite-who-new-dark invite-who-new-contacts invite-who-new-contacts-dark invite-who-story-hint invite-who-faces-dark invite-card
motion-trails motion-trails-dark motion-strings motion-strings-dark motion-count-mid
invite-activity-ask invite-activity-ask-light invite-night-ask invite-night-asked invite-night-ask-light
prompts-activity prompts-activity-dark prompts-activity-more prompts-activity-more-dark
route-were-you-there route-were-you-there-dark route-added route-added-dark
week-mon-feed-dark week-mon-feed-quiet-dark week-thu-feed-dark
week-sat-feed-dark
week-sat-plan-dark week-sat-send-dark week-thu-send-dark week-sat-caught-up-dark week-mon-story-row-dark
week-mon-feed week-thu-feed week-sat-send week-sat-memory week-sat-seen week-sat-seen-dark
feed-mix feed-mix-dark feed-mix@2 nights-together nights-together-dark
plan-row plan-make-empty plan-make plan-start plan-stop plan-invite plan-in plan-now plan-owner plan-people plan-people-failed plan-hosted plan-code plan-log-card
plan-row-dark plan-make-empty-dark plan-make-dark plan-start-dark plan-stop-dark plan-invite-dark plan-in-dark plan-now-dark plan-owner-dark plan-people-dark plan-people-failed-dark plan-hosted-dark plan-code-dark plan-log-card-dark
guide-feed guide-nophotos guide-nophotos-dark guide-plan guide-people guide-lit guide-sky guide-sky-new guide-log guide-log-first
guide-feed-dark guide-plan-dark guide-people-dark guide-lit-dark guide-sky-dark guide-sky-new-dark guide-log-dark guide-log-first-dark tips tips-dark
night-page-sky night-page-sky-dark night-page-sky-v2 night-page-sky-v3 night-page-sky-moonless
share-card-sky share-card-sky-dark
home-widget home-widget-dark home-widget-plan home-widget-plan-dark home-widget-quiet home-widget-quiet-dark
story-card story-card-bright story-card-none story-card-many story-card-long story-card-solo
nye-feed nye-midnight nye-day nye-later nye-photos-eve nye-photos-after
nye-feed-dark nye-midnight-dark nye-day-dark nye-later-dark nye-photos-eve-dark nye-photos-after-dark
nye-pack-card nye-pack-card-dark nye-pack-dark nye-pack-open-dark nye-pack-open-plain-dark
loading-feed loading-explore loading-launch loading-feed-dark loading-explore-dark loading-launch-dark"
# Only at the accessibility sizes, after the list above: the next page down (`@2`) of screens whose
# content or buttons are below the fold there.
XL_SCREENS="rank-recap@2 rank-reveal@2 rank-year@4 rank-profile-top10@2 rank-showdown@2
rank-compare@2 rank-night@2 rank-night-dark@2 year-pack-dark@2 year-pack-open-dark@2 year-pack-profile-dark@2
log-draft@2 log-empty@2 stop-search-map@2 who-selected@2 who-contacts@2 who-contacts@3 who-faster@2
who-faster@3 who-invite-batch@2 autodraft-card@2 autodraft-photo-ask@2 autodraft-photo-ask@3 autodraft-log@2
login-failed@2 age-gate-signup@2 signup-after-failed-login@2 signup-first-launch@2 signup-first-launch@3
signup-apple@2 signup-apple-form@2
signup-invited@2 signup-invited@3 signup-invited-dark@2 report-form@2 report-sent@2 added-night@2
added-night-dark@2 share-end@2 share-end-dark@2 import-sources@2 import-card-open@3 import-card-open-dark@2
lists-bars-only@2 lists@2 place-photos@2 place-map@2 feed-own@2 nav-feed@2 nav-activity@2 feed-quiet-own@2
explore-neighbourhood-focus@2
profile-v2-people@3 profile-v2-people@4 profile-v2-people@5 profile-v2-nights@5 profile-v2-nights@6
profile-v2-gallery@3 profile-v2-gallery@4 profile-v2-gallery@5 people-web-8@4 people-web-8@5 people-web-40@4
people-web-40@5 people-web-follows@4 people-web-follows@5 people-web-xl@4 people-list@4
people-web-friend@3 people-list@3 people-list-empty@3 profile-v2-friend@2 profile-v2-friend@3
shelf-own@2 shelf-own-dark@2 shelf-own-card@2 shelf-own-hidden@3 shelf-friend@2 shelf-friend-dark@2
night-card@2 night-card-plain@2 empty-profile-nights@2 empty-profile-gallery@2 empty-profile-gallery-solo@3 empty-profile-gallery-solo@4 night-page-solo@2 night-page-solo@3
night@2 night-friend@2 night-public@2
invite-who@2 invite-who-added@2 invite-who-new@2 invite-who-new-picked@2
hof-reveal-marked@2 hof-night@2 hof-profile@2 hof-profile-friend@3 hof-feed@2
prompts-activity@2"
if [[ -n "${SCREENS:-}" ]]; then
  XL_SCREENS=""
else
  SCREENS="$DEFAULT_SCREENS"
fi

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
# animations. Other screens are static.
wait_for() {
  case "$1" in
    # `<screen>@<page>` scrolls 2.5 s after launch (5.5 s on log-*, after its scripted taps).
    log-*@*|explore*@*|import-*@*) echo 10 ;;
    rank-*@*) echo 8 ;;
    *@*) echo 7 ;;
    # Scrolls to the Hall of Fame shelf, again and again for 5 s after it appears.
    hof-profile|hof-profile-dark) echo 7 ;;
    # Scrolls down bit by bit until the nights are under the pinned tabs (about 6 s at the largest text).
    profile-v2-nights-pinned*) echo 15 ;;
    # The form opens, fills in and closes again.
    log-*-close) echo 11 ;;
    log-*) echo 8 ;;
    # Map tiles; and Settings screens that push one or two screens after they appear.
    explore*|loading-explore*|settings-*|account-*) echo 6 ;;
    # Map tiles come over the network.
    import-*|place-callout*) echo 8 ;;
    stop-search-map*) echo 6 ;;
    # feed-own*-night scrolls to your night 1 s after the feed lays out.
    feed-own*) echo 6 ;;
    # The page comes up, then the pack over it.
    year-pack-open*) echo 7 ;;
    # rank-*: the made-up nights load, then the page scrolls 1.5 s later.
    rank-*) echo 7 ;;
    # The cards' maps are drawn from Apple's tiles.
    night-card*|feed-cards*|feed-mix*) echo 8 ;;
    # The week's rhythm: photos from disk, map tiles, and a scroll 0.6 to 0.8 s after it lays out.
    week-*) echo 6 ;;
    *) echo 4 ;;
  esac
}

# A slow simulator sometimes hasn't drawn the app yet and still shows the launch screen.
# A blank picture is about 76 KB and the emptiest real screen about 118 KB.
looks_blank() {
  [[ "$(stat -f %z "$1")" -lt 100000 ]]
}

shoot() {
  local screen="$1" file="$2"
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE_ID" -LoreShotScreen "$screen" >/dev/null
  sleep "$(wait_for "$screen")"
  xcrun simctl io "$UDID" screenshot --type=png "$file" >/dev/null
  if looks_blank "$file"; then
    echo "  $screen looks blank; taking it again"
    sleep 8
    xcrun simctl io "$UDID" screenshot --type=png "$file" >/dev/null
  fi
  if looks_blank "$file"; then
    # Give a slow launch a little longer without restarting the scenario.
    echo "  $screen is still blank; waiting longer"
    sleep 15
    xcrun simctl io "$UDID" screenshot --type=png "$file" >/dev/null
  fi
  if looks_blank "$file"; then
    # Restart the whole scenario, including its scripted taps. If this also stays blank,
    # leave the capture for the diff harness to flag.
    echo "  $screen is still blank; relaunching the app"
    xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE_ID" -LoreShotScreen "$screen" >/dev/null
    sleep "$(( $(wait_for "$screen") + 8 ))"
    xcrun simctl io "$UDID" screenshot --type=png "$file" >/dev/null
    if looks_blank "$file"; then
      sleep 8
      xcrun simctl io "$UDID" screenshot --type=png "$file" >/dev/null
    fi
  fi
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
  screens="$SCREENS"
  [[ "$size" == accessibility* ]] && screens="$SCREENS $XL_SCREENS"
  for screen in $screens; do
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
