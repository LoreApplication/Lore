import Foundation

/// The server, one feature at a time. A screen asks for the feature it uses, for example
/// `LoreAPI.feed.fetchRankedFeed(offset: 0)`, and sees only that protocol. `SupabaseAPI.shared`
/// answers all of them, and still works on its own.
enum LoreAPI {
    /// Who is signed in on this phone, and their session.
    static var session: any SessionAPI { SupabaseAPI.shared }
    /// Signing up, signing in (email or Apple) and resetting a forgotten password.
    static var auth: any AuthAPI { SupabaseAPI.shared }
    /// The signed-in account: username, email, password, phone, privacy switches, deleting it.
    static var account: any AccountAPI { SupabaseAPI.shared }
    /// Saving your nights, reading them back, who can see one, and deleting one.
    static var nights: any NightsAPI { SupabaseAPI.shared }
    /// Changing a night that is already saved, and adding a ranked stop to it.
    static var nightEditing: any NightEditingAPI { SupabaseAPI.shared }
    /// Who was there: tags, people without Lore, claimed invites, leaving and rejoining.
    static var nightTags: any NightTagsAPI { SupabaseAPI.shared }
    /// One night, several people: comparing, linked copies, share links, asks and takes.
    static var sharedNights: any SharedNightsAPI { SupabaseAPI.shared }
    /// Reading nights: the feed, the map, one linked night and your own.
    static var feed: any FeedAPI { SupabaseAPI.shared }
    /// Likes, reactions, comments and the Hall of Fame.
    static var social: any SocialAPI { SupabaseAPI.shared }
    /// Following, follow requests and followers.
    static var follows: any FollowsAPI { SupabaseAPI.shared }
    /// Finding people: contacts, search, suggestions, your People and circles.
    static var people: any PeopleAPI { SupabaseAPI.shared }
    /// Profiles, yours and friends': photo, stats, badges, ranks and leaderboards.
    static var profiles: any ProfilesAPI { SupabaseAPI.shared }
    /// Blocking and reporting.
    static var safety: any SafetyAPI { SupabaseAPI.shared }
    /// A night's photos: reading, cover and top picks, deleting, and friends' photos.
    static var nightPhotos: any NightPhotosAPI { SupabaseAPI.shared }
    /// Sending night and stop photos to the server.
    static var photoUploads: any PhotoUploadsAPI { SupabaseAPI.shared }
    /// Signed links for private photos and cards.
    static var photoLinks: any PhotoLinksAPI { SupabaseAPI.shared }
    /// A night's saved share card.
    static var shareCards: any ShareCardsAPI { SupabaseAPI.shared }
    /// Explore, venues, Activity and Deepvision.
    static var explore: any ExploreAPI { SupabaseAPI.shared }
    /// Want to Try and your lists.
    static var lists: any ListsAPI { SupabaseAPI.shared }
    /// Night plans and their invites.
    static var plans: any PlansAPI { SupabaseAPI.shared }
    /// This phone's push token.
    static var push: any PushAPI { SupabaseAPI.shared }
    /// Settings the server holds for the app, and error reports.
    static var appConfig: any AppConfigAPI { SupabaseAPI.shared }
}
