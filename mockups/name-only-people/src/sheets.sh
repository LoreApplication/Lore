#!/bin/sh
# Rebuilds the sheets from screens/*.jpg. Run from mockups/name-only-people/screens.
S=${MKSHEET:-/home/claude/mksheet.py}
python3 $S ../sheet-name-only-people.png s1-search-theo-light.jpg s2-search-first-time-light.jpg s3-link-offer-light.jpg s4-linked-light.jpg s5-send-ask-light.jpg s6-ask-share-light.jpg s7-joined-confirm-light.jpg
python3 $S ../sheet-name-only-people-dark.png s1-search-theo-dark.jpg s2-search-first-time-dark.jpg s3-link-offer-dark.jpg s4-linked-dark.jpg s5-send-ask-dark.jpg s6-ask-share-dark.jpg s7-joined-confirm-dark.jpg
python3 $S ../sheet-name-only-people-rounds.png r1-search-light.jpg r2-search-light.jpg s1-search-theo-light.jpg r1-link-light.jpg r2-link-light.jpg s3-link-offer-light.jpg r1-joined-light.jpg s7-joined-confirm-light.jpg
