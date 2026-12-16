# Competitive teardown and positioning lines

**Strategy notes, not product copy.** From the Consultant's teardown (Lore Launch Package, file 01).
- The competitor sections are the Consultant's text, kept as written. Its own caveat stands: *"a qualitative strategy assessment based on general product knowledge; current competitor features have not been independently verified."* Nobody has checked them for this doc either.
- What was checked is every claim about **Lore**. It was compared with the code on `main` (Dec 9), and each "Opportunity" now says whether Lore already does it.
- Don't put competitor names in App Store keywords (Apple doesn't allow it; see [app-store.md](app-store.md)).

> Lore owns the night, not just the venue.

## Competitors

### Beli: closest conceptual competitor
- **Strength:** comparative restaurant rankings, personal taste histories and social recommendations.
- **Gap:** a restaurant is only one chapter of a night. A great evening can span several venues.
- **Opportunity:** make the reveal emotionally rewarding by showing which memories the new night overtakes.
- **Lore today:** the reveal shows "{band} · ranked #N of T", the score once 10 nights are ranked, and how the night compares with its stops' average. It doesn't show which nights it passed. That's an idea, and it depends on the ranking rework.

### Corner: social discovery
- **Strength:** curated places, maps and social discovery.
- **Gap:** a saved pin is a plan, not necessarily a memory.
- **Opportunity:** let friends save or recreate an entire itinerary, in stop order.
- **Lore today:** partly there. **Save** on a friend's night in the Feed adds it to Want to try, and Want to try checks places off when you log a night there. Recreating a night stop by stop isn't a feature.

### Google Maps: utility incumbent
- **Strength:** broad place coverage, navigation, saved and shared lists.
- **Gap:** pins lack the context of a shared evening.
- **Opportunity:** a memory map showing nights, companions and rankings at each venue.
- **Lore today:** mostly exists. Profile → **Map of places** has Mine and Friends views, and a spot's page lists every night you had there. Lore's place search uses Apple Maps.

### Yelp: decision support
- **Strength:** reviews, business information and discovery.
- **Gap:** anonymous business evaluations are different from personal experiences.
- **Opportunity:** show how a venue fits into friends' highest-ranked nights.
- **Lore today:** partly. The map's Friends view and friends' nights in the Feed show where people you follow went. Nothing ranks a place by friends' nights, and a friend's profile has no top-spots list.

### Instagram Stories: attention incumbent
- **Strength:** frictionless visual sharing and an established social graph.
- **Gap:** stories and archives are not naturally structured into comparable nights.
- **Opportunity:** shareable reveal cards and web links that work without an installation.
- **Lore today:** the share card exists. It's a torn-paper collage image, sent through the iOS share sheet, that anyone can see without the app. **Web links to a night don't exist.** The only web page is the invite page. A night link would be new work: a public page, link revocation, and what a private account's link shows. It also touches the privacy policy.

## Strategic priorities (Consultant)

Build personal history, friend-group history, experience-level data, a satisfying ranking ritual and organic distribution through sharing. The Consultant's own note stands: proposed features above are ideas, not confirmed functionality.

Where Lore is on each, from `main`:
- **Personal history:** yes. Nights, spots, the map, search and Year in review.
- **Friend-group history:** follows, the Feed, tags, likes and comments, and the friend leaderboard. Compare-with-friends has database work but no screen yet.
- **Ranking ritual:** yes. It's being reworked.
- **Sharing:** the image card and invite links only.

## Five positioning lines

| Line | Notes |
|---|---|
| Good nights deserve good lore. | Strong. But it uses "lore" in lowercase as a common noun, and [style-guide.md](style-guide.md) says "Lore", never "lore". **Human decides** whether the brand pun is the one allowed exception. |
| Your nights out, ranked. | Accurate, and close to the current subtitle "Every night out, ranked." and the share card's "your nights, ranked". Already listed as a subtitle alternate in [app-store.md](app-store.md). |
| Go out. Make memories. Make lore. | Same lowercase-"lore" question. |
| The stories behind your favorite spots. | Accurate. Lore keeps every night at a spot. |
| Some nights make history. Yours make lore. | Same lowercase-"lore" question. It reads more like a campaign line. |

The Consultant recommends the first as the brand tagline and the second as the functional descriptor. That's a brand call for Ben and Noah. The second already matches the shipped subtitle, so it costs nothing. The first needs the style-guide decision above.

**Not adopted:** the Consultant's App Store copy positions Lore as a New York app ("Lore is where New York keeps its nights out", "Built for New York"). Nothing in the app is New York-specific. Place search works in any city, and the style guide's own examples are in San Francisco. Launching in New York is a go-to-market choice. Saying "built for New York" in the listing is a product claim. **Human decides** whether to make it.
