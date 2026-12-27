# Place search

How finding a place works when someone adds a stop to a night.

## What the person sees

1. On "The itinerary" step of a new night, or under "Add a stop" in Edit night, there is a field that says "Search a place…".
2. After two letters, up to six suggestions appear under the field. They are real places from Apple Maps (restaurants, bars, cafes, theaters, parks and so on), each with its address line.
3. Tapping a suggestion adds it to the night right away. For a moment the stop says "tagging…" while Lore looks the place up. Then it shows the place's name, its category (Dinner, Drinks, Coffee, Activity or Other), and its area, such as "Brooklyn, NY". Its location is saved too, so the stop can show up on the map.
4. Typing a name and tapping + also adds the stop, with the name exactly as typed. Lore still tries to look it up for the category, area and location.

## Which city it looks in

The search on a night ("Add a stop", "Add a place", "Somewhere else", "Change place", and "Search another place" on a suggested night or the morning draft) stays in the night's city. The rules are in LoreCore (`PlaceSearchCity`, `PlaceSearchScope`), so they're tested without MapKit.

- The city is the one of the stop being changed, or the one most of the night was in. Results and suggestions outside it don't show, and a typed name is only looked up there. When the city has nothing by that name the field says so, and + still adds it.
- New York is all five boroughs, by the city's outline. Hoboken and Yonkers are out.
- In Australia and Japan Apple's city line names a suburb or a ward, so there it's anything within 20 km. The same goes for a stop with no city line.
- With no stop to go by, places around the phone come first (if Location is already allowed), and others show only when there are none. With no location either, everything shows.
- Edit night, the want-to-do list and the Google Maps import search everywhere.

The map over the results sits on that city from the first letters typed and doesn't move while typing (`StopSearchCamera`). Tapping a pin moves it, and so does "Show results", which appears when every pin is out of view.

## When search is down

Adding a stop never depends on search.

- If suggestions can't load, the field shows "Couldn't reach search. Type the name and hit +."
- A typed name is added immediately. If the lookup fails, or takes longer than 8 seconds, the stop keeps the name as typed and the category chip that was selected. It has no area and no map location.
- A tapped suggestion that can't be looked up is kept the same way, under the name shown in the list.
- A typed name that Apple Maps matches to something outside Lore's categories keeps the selected chip too.

## Where the data comes from

Apple MapKit only, which ships with iOS. There is no third-party place API, no geocoding service, no API key, and nothing to pay for.

- Suggestions: `MKLocalSearchCompleter`, limited to points of interest.
- Details for a picked or typed place: `MKLocalSearch`.
- Both live in `LoreApp/VenueSearch.swift`. The add flow (`LoreApp/Views/AddFlow.swift`), Edit night (`LoreApp/Views/EditNightView.swift`) and the want-to-do list share it.

The text typed in the field goes to Apple to get suggestions. Lore's own server only receives the finished stop: name, category, area and coordinates.

## How Apple's categories map to Lore's

| Apple Maps | Lore category | Tag |
|---|---|---|
| Restaurant, bakery, food market | Dinner | Restaurant |
| Cafe | Coffee | Cafe |
| Nightlife, brewery, winery | Drinks | Bar |
| Movie theater, museum, theater, stadium | Activity | Movie, Museum, Theater, Sporting event |
| Park, national park, beach, campground, marina | Activity | Outdoors |
| Amusement park, aquarium, zoo, fitness center | Activity | Amusement park, Aquarium, Zoo, Fitness |
| Anything else | Other | none |

Apple Maps has no "club" category. A club comes back as nightlife, which would make it Drinks. So when the Club chip is selected and Apple says nightlife, the stop stays Club and still gets its area and location.

## Limits

- Apple Maps does not give a price level, so stops from search have no "$$".
- iOS 17 has no stable place id from MapKit, so none is stored.
- A stop added from Edit night stays on this phone. Edit night does not send new stops to the server, and that was true before this work.
