import Foundation

// MARK: - What kind of place a photo's words say it is
//
// "PIZZA" on a wall doesn't name a place, so `PlaceText` leaves it out: every other block has a
// pizzeria. But it does say what the place serves, and one of the places nearby may have that very
// word in its name. This reads those words, and `Deepvision.rank` weighs them as a hint of their own
// (`DeepvisionSignal.textKind`), well under a sign with the name on it.
//
// Two strengths, because the words aren't equally telling:
// - What a kitchen is known for, or what people come to do ("pizza", "ramen", "karaoke"). On the
//   wall of a place that has the word in its name, it counts for half a sign.
// - What a place calls itself ("tavern", "lounge", "cafe"): a tie-breaker between neighbors.
// What's on every wall and every menu ("bar", "wine", "beer", "cocktails") is neither, and isn't here:
// it says nothing about which place this is, and the scorer goes on as if it weren't read.
//
// Noise is kept down three ways. A long line is a sentence or a menu's small print, not a sign, and
// is left out. The words only count whole and as read. And a menu that has everything on it (tacos,
// burgers and sushi) says little about any one, so what it says is shared between them.

public enum PlaceTextKind: String, CaseIterable, Sendable {
    // What a kitchen is known for, or what people come to do.
    case pizza, sushi, ramen, noodles, tacos, burgers, steak, barbecue, dumplings, seafood, chicken, bagels, donuts
    case iceCream, bakery, karaoke, comedy, jazz, bowling, billiards
    // What a place calls itself.
    case pub, club, lounge, brewery, coffee

    /// The words that say it, in a photo and in a place's name alike.
    var words: Set<String> {
        switch self {
        case .pizza: return ["pizza", "pizzas", "pizzeria", "pizzette"]
        case .sushi: return ["sushi", "sashimi", "omakase", "nigiri"]
        case .ramen: return ["ramen", "tonkotsu"]
        case .noodles: return ["noodle", "noodles", "udon", "soba", "pho"]
        case .tacos: return ["taco", "tacos", "taqueria", "burrito", "burritos", "quesadilla", "quesadillas"]
        case .burgers: return ["burger", "burgers", "hamburger", "hamburgers", "cheeseburger", "cheeseburgers"]
        case .steak: return ["steak", "steaks", "steakhouse", "chophouse"]
        case .barbecue: return ["bbq", "barbecue", "barbeque", "smokehouse", "brisket"]
        case .dumplings: return ["dumpling", "dumplings", "bao"]
        case .seafood: return ["seafood", "oyster", "oysters", "lobster", "clam", "clams", "crab", "crabs"]
        case .chicken: return ["chicken", "wings"]
        case .bagels: return ["bagel", "bagels"]
        case .donuts: return ["donut", "donuts", "doughnut", "doughnuts"]
        case .iceCream: return ["gelato", "gelateria", "creamery"]
        case .bakery: return ["bakery", "patisserie", "boulangerie"]
        case .karaoke: return ["karaoke"]
        case .comedy: return ["comedy"]
        case .jazz: return ["jazz"]
        case .bowling: return ["bowling"]
        case .billiards: return ["billiards"]
        case .pub: return ["pub", "tavern", "saloon", "alehouse"]
        case .club: return ["club", "nightclub", "disco", "discotheque"]
        case .lounge: return ["lounge"]
        case .brewery: return ["brewery", "brewing", "taproom", "biergarten"]
        case .coffee: return ["coffee", "cafe", "espresso", "roasters"]
        }
    }

    /// What a place calls itself, and half the block does too.
    var isGeneral: Bool {
        switch self {
        case .pub, .club, .lounge, .brewery, .coffee: return true
        default: return false
        }
    }

    /// The category of place that serves it, when there's one. General words back no category: a
    /// restaurant's menu says "coffee" as loudly as a coffee shop's.
    var category: Category? {
        switch self {
        case .pizza, .sushi, .ramen, .noodles, .tacos, .burgers, .steak, .barbecue, .dumplings, .seafood, .chicken,
             .bagels, .donuts, .iceCream, .bakery: return .dinner
        case .comedy, .jazz, .bowling: return .activity
        case .karaoke, .billiards: return .drinks
        case .pub, .club, .lounge, .brewery, .coffee: return nil
        }
    }

    // MARK: The numbers

    /// The most the words add to a place with the same thing in its name: half a sign.
    public static let namedBoost = PlaceGuess.photoTextBoost * 0.5
    /// For a general word.
    public static let generalBoost = 0.4
    /// To a place of the category that serves it, with nothing in its name either way.
    public static let categoryBoost = 0.25
    /// The words plainly fit the place's name from here: it was open, whatever hours its kind keeps.
    static let namedFrom = namedBoost * 0.5

    // MARK: Reading

    /// The kinds of place `text` (each photo's lines) speaks of, each with how much it says, 0 to 1.
    public static func read(_ text: [[String]]) -> [PlaceTextKind: Double] {
        let words = Set(text.flatMap { $0 }.map(nameWords).filter { $0.count <= PlaceText.maxMentionWords }.flatMap { $0 })
        guard !words.isEmpty else { return [:] }
        let found = allCases.filter { !$0.words.isDisjoint(with: words) }
        // A kind of kitchen shares only with other kitchens: a pizzeria sells coffee too.
        let share = 1 / Double(max(1, found.filter { !$0.isGeneral }.count))
        let generalShare = 1 / Double(max(1, found.filter(\.isGeneral).count))
        return Dictionary(uniqueKeysWithValues: found.map { ($0, $0.isGeneral ? generalShare : share) })
    }

    /// The kinds a place's own name speaks of.
    static func named(_ name: String) -> Set<PlaceTextKind> {
        let words = Set(nameWords(name))
        return Set(allCases.filter { !$0.words.isDisjoint(with: words) })
    }

    /// What the words read (`read`) add to a place's score: the best of what they say about its name
    /// and its category, never a sum. An office gets nothing.
    public static func boost(_ read: [PlaceTextKind: Double], name: String, category: Category, kind: PlaceKind) -> Double {
        guard !read.isEmpty, kind != .office, kind != .business else { return 0 }
        let own = named(name)
        // A place whose name says it serves something else isn't backed by its category.
        let servesElse = own.contains { !$0.isGeneral }
        return read.map { said, share in
            if own.contains(said) { return share * (said.isGeneral ? generalBoost : namedBoost) }
            return said.category == category && !servesElse && kind.label == nil ? share * categoryBoost : 0
        }.max() ?? 0
    }
}
