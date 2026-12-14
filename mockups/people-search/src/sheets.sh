#!/bin/sh
# Rebuilds every sheet in mockups/people-search from screens/*.jpg. Run from mockups/people-search/screens.
S=${MKSHEET:-/home/claude/mksheet.py}
python3 $S ../sheet-people-search-flow.png d01-feed-doors-light.jpg s01-search-empty-light.jpg s02-search-sam-light.jpg s03-search-realname-light.jpg s04-search-none-light.jpg d04-profile-light.jpg
python3 $S ../sheet-people-search-browse.png s01-search-empty-light.jpg s05-search-contacts-light.jpg s06-search-cold-light.jpg
python3 $S ../sheet-people-search-doors.png d01-feed-doors-light.jpg d02-night-doors-light.jpg d03-who-was-there-light.jpg d04-profile-light.jpg d05-private-light.jpg d06-private-requested-light.jpg
python3 $S ../sheet-people-search-dark.png s01-search-empty-dark.jpg s02-search-sam-dark.jpg s06-search-cold-dark.jpg d02-night-doors-dark.jpg d03-who-was-there-dark.jpg d05-private-dark.jpg
python3 $S ../sheet-people-search-rounds.png r1-search-light.jpg r2-search-light.jpg s01-search-empty-light.jpg r1-fire-light.jpg r2-fire-light.jpg f01-fire-light.jpg
python3 $S ../sheet-fire-tab.png f01-fire-light.jpg f02-fire-scrolled-light.jpg f03-fire-sources-light.jpg d01-feed-doors-light.jpg
python3 $S ../sheet-fire-cold-start.png c01-fire-today-light.jpg c02-fire-new-light.jpg c03-fire-ladder-light.jpg
python3 $S ../sheet-fire-dark.png f01-fire-dark.jpg f02-fire-scrolled-dark.jpg c01-fire-today-dark.jpg c02-fire-new-dark.jpg c03-fire-ladder-dark.jpg
python3 $S ../sheet-fire-map.png n01-fire-peek-crown-dark.jpg n03-fire-route-dark.jpg n04-fire-crowd-dark.jpg n09-fire-zoom-dark.jpg n11-fire-search-dark.jpg n01-fire-peek-crown-light.jpg n03-fire-route-light.jpg
python3 $S ../sheet-fire-map-states.png n01-fire-peek-crown-dark.jpg n02-fire-peek-rooftop-dark.jpg n10-fire-peek-fire-dark.jpg n05-fire-half-dark.jpg n06-fire-full-dark.jpg n07-fire-weekend-dark.jpg n08-fire-month-dark.jpg
python3 $S ../sheet-fire-map-cold-start.png q01-fire-cold-today-dark.jpg q02-fire-cold-pick-dark.jpg q03-fire-cold-new-dark.jpg q04-fire-picks-fade-dark.jpg q01-fire-cold-today-light.jpg
python3 $S ../sheet-fire-map-rounds.png f01-fire-light.jpg r4-fire-map-dark.jpg r5-fire-map-dark.jpg m01-fire-map-peek-dark.jpg r7-fire-map-dark.jpg r8-fire-map-dark.jpg n01-fire-peek-crown-dark.jpg
python3 $S ../sheet-tabbar-options.png u01-tabsA-dark.jpg u02-search-tabA-dark.jpg u03-tabsB-dark.jpg u04-activity-dark.jpg u04-activity-light.jpg
python3 $S ../sheet-tab-name-options.png v0-name-explore-dark.jpg v1-name-tonight-dark.jpg v2-name-scene-dark.jpg v3-name-out-dark.jpg v4-name-map-dark.jpg
