import Foundation
import LoreCore

/// Reading nights: the feed, the map, one linked night and your own.
protocol FeedAPI: AnyObject {
    func fetchFeed(followedIds: [String], offset: Int) async throws -> [SBNight]
    func fetchFeedNight(id: String) async throws -> SBNight?
    func fetchFeedNights(ids: [String], asksForEverySide: Bool) async throws -> [SBNight]
    func fetchFriendPhotos(nightId: String, originalId: String?) async -> [String]?
    func fetchRankedFeed(offset: Int) async throws -> RankedFeedPage
    func fetchMapNights(friends: Bool, named: Bool) async throws -> [SBNight]
    func fetchLinkedNight(id: String) async throws -> LinkedNight?
    func fetchMyNights() async throws -> [SBNight]
    func withCardDetails(_ nights: [SBNight]) async -> [SBNight]
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension FeedAPI {
    func fetchFeedNights(ids: [String]) async throws -> [SBNight] {
        try await fetchFeedNights(ids: ids, asksForEverySide: false)
    }
    func fetchMapNights(friends: Bool) async throws -> [SBNight] {
        try await fetchMapNights(friends: friends, named: true)
    }
}

extension SupabaseAPI: FeedAPI {}

extension SupabaseAPI {
    // MARK: Feed

    static let feedPageSize = 20

    /// Richest select first. A page steps down when PostgREST rejects one, so a database
    /// without `night_tags` or `night_photos.stop_id` still serves the feed. Author names
    /// are not embedded: `users` only returns the caller's own row, so they are filled
    /// from `public_profiles` afterwards.
    private static let feedSelects: [String] = [
        "*,stops(*),night_photos(id,url,stop_id),night_tags(tagged_user_id)",
        "*,stops(*),night_photos(id,url),night_tags(tagged_user_id)",
        "*,stops(*),night_photos(id,url,stop_id)",
        "*,stops(*),night_photos(id,url)",
    ]

    /// The most rows the server answers in one request (Supabase's default max rows).
    static let maxRowsPerRequest = 1000

    /// Every row of a read that can pass `maxRowsPerRequest`. One unpaged request silently left the
    /// rest out. `order` has to end in something unique, so no row falls between two pages.
    func callForAllRows<T: Decodable>(_ type: T.Type, _ path: String, params: [String: String],
                                              order: String) async throws -> [T] {
        var out: [T] = []
        while true {
            var page = params
            page["order"] = order
            page["limit"] = "\(SupabaseAPI.maxRowsPerRequest)"
            if !out.isEmpty { page["offset"] = "\(out.count)" }
            let rows = try decode([T].self, try await call(path, params: page))
            out += rows
            guard rows.count >= SupabaseAPI.maxRowsPerRequest else { return out }
        }
    }

    /// One page of nights posted by `followedIds`, newest first. The server filters on those ids.
    /// Blocked accounts are taken out of the filter, and their tags out of other people's nights.
    func fetchFeed(followedIds: [String], offset: Int) async throws -> [SBNight] {
        let authors = followedIds.filter { !isBlocked($0) }
        guard isLoggedIn, !authors.isEmpty else { return [] }
        let perf = PerfSignpost.begin("feed.fetch")
        defer { PerfSignpost.end(perf) }
        var params = [
            "order": "created_at.desc,id.desc",
            "limit": "\(SupabaseAPI.feedPageSize)",
            "night_photos.order": "created_at.asc",
        ]
        if authors.count > SupabaseAPI.maxAuthorsPerRequest {
            let ids = try await newestNightIds(by: authors, offset: offset, limit: SupabaseAPI.feedPageSize)
            guard !ids.isEmpty else { return [] }
            params["id"] = "in.(\(ids.joined(separator: ",")))"
        } else {
            params["user_id"] = "in.(\(authors.joined(separator: ",")))"
            params["offset"] = "\(offset)"
        }
        var index = offset == 0 ? 0 : feedSelectIndex
        var nights: [SBNight] = []
        while true {
            params["select"] = SupabaseAPI.feedSelects[index]
            do {
                let data = try await call("/rest/v1/nights", params: params)
                feedSelectIndex = index
                nights = try decode([SBNight].self, data)
                for i in nights.indices {
                    nights[i].nightTags = nights[i].nightTags?.filter { !isBlocked($0.taggedUserId) }
                }
                break
            } catch let error where isFeedSchemaError(error) && index + 1 < SupabaseAPI.feedSelects.count {
                index += 1
            }
        }
        await enrichFeed(&nights)
        return nights
    }

    /// One night as the feed reads it, with its photos, places and people: what the full night page
    /// shows. Nil when you can't read it (the public version is `fetchLinkedNight`'s) or its owner is
    /// blocked.
    func fetchFeedNight(id: String) async throws -> SBNight? {
        try await fetchFeedNights(ids: [id], asksForEverySide: true).first
    }

    /// Several of them at once, in no set order. `asksForEverySide` is `enrichFeed`'s.
    func fetchFeedNights(ids: [String], asksForEverySide: Bool = false) async throws -> [SBNight] {
        let wanted = ids.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !wanted.isEmpty else { return [] }
        var params = ["id": wanted.count == 1 ? "eq.\(wanted[0])" : "in.(\(wanted.joined(separator: ",")))",
                      "limit": "\(wanted.count)", "night_photos.order": "created_at.asc"]
        var index = feedSelectIndex
        while true {
            params["select"] = SupabaseAPI.feedSelects[index]
            do {
                let data = try await call("/rest/v1/nights", params: params)
                var nights = try decode([SBNight].self, data).filter { !isBlocked($0.userId) }
                for i in nights.indices {
                    nights[i].nightTags = nights[i].nightTags?.filter { !isBlocked($0.taggedUserId) }
                }
                await enrichFeed(&nights, asksForEverySide: asksForEverySide)
                return nights
            } catch let error where isFeedSchemaError(error) && index + 1 < SupabaseAPI.feedSelects.count {
                index += 1
            }
        }
    }

    /// The most people one `user_id=in.(…)` filter names. Someone who follows several hundred (first
    /// run can follow 300 at once) made a URL too long to send, so the feed's older nights and
    /// friends' places didn't load.
    static let maxAuthorsPerRequest = 100

    /// A night's place in a newest-first list. The server writes every time in UTC and trims trailing
    /// zeros, so comparing the text compares the times.
    struct NightStamp: Decodable, Equatable {
        let id: String
        let createdAt: String
        enum CodingKeys: String, CodingKey { case id; case createdAt = "created_at" }
    }

    /// `offset` then `limit` of several newest-first lists read as one. Each list has to hold its
    /// first `offset + limit` rows. Pure, for tests.
    static func newest(_ lists: [[NightStamp]], offset: Int, limit: Int) -> [String] {
        let merged: [NightStamp] = Array(lists.joined())
        let all: [NightStamp] = merged.sorted { (a: NightStamp, b: NightStamp) -> Bool in
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.id > b.id
        }
        let page: ArraySlice<NightStamp> = all.dropFirst(max(0, offset)).prefix(max(0, limit))
        return page.map { $0.id }
    }

    /// Ids of the newest nights by a long list of people, asked for in parts: ids and times only,
    /// then the caller reads the page's own nights in full.
    private func newestNightIds(by authors: [String], offset: Int, limit: Int) async throws -> [String] {
        var lists: [[NightStamp]] = []
        for chunk in chunked(authors, size: SupabaseAPI.maxAuthorsPerRequest) {
            let data = try await call("/rest/v1/nights", params: [
                "user_id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,created_at",
                "order": "created_at.desc,id.desc",
                "limit": "\(offset + limit)",
            ])
            lists.append(try decode([NightStamp].self, data))
        }
        return Self.newest(lists, offset: offset, limit: limit)
    }

    /// A select failed because a table, column, relationship, or grant is missing.
    func isFeedSchemaError(_ error: Error) -> Bool {
        guard let e = error as? Err else { return false }
        if case .missingTable = e { return true }
        if case .http(_, let code, _) = e {
            return ["PGRST200", "PGRST205", "PGRST204", "42P01", "42703", "42501"].contains(code ?? "")
        }
        return false
    }

    /// Author and tagged-friend names, chosen covers and signed photo links: asked for together, as
    /// none needs another's answer, then filled in (`fillFeed`). One that fails is left out.
    ///
    /// The others' photos of a shared night come from the nights on the page, and from one more request
    /// beside these when a copy on it has none of its own. `asksForEverySide`: also when it has some, or
    /// is the original (a night opened on its own page). A page with no shared night asks for nothing more.
    private func enrichFeed(_ nights: inout [SBNight], asksForEverySide: Bool = false) async {
        guard !nights.isEmpty else { return }
        let asked = nights
        let sides = asked.map {
            SharedNight(id: $0.id, ownerId: $0.userId, sourceId: $0.taggedFromNightId, isPrivate: $0.visibility == "private",
                        stored: ($0.nightPhotos ?? []).map(\.url))
        }
        let originals = asksForEverySide ? sides.map { $0.sourceId ?? $0.id }
                                         : SharedNightPhotos.originalsToLoad(for: sides)
        async let profiles = feedProfiles(asked)
        async let covers = chosenCovers(asked)
        async let links = resolveNightPhotoURLs(sides.flatMap(\.photos))
        async let more = fetchSharedSides(originals: originals)
        let own = await links
        // Signed after the page's own, so one that is on the page too keeps the same link.
        let known = await more + sides
        let friendPhotos = await signedFriendPhotos(for: sides, known: known)
        let added = await signedPhotos(SharedNightPhotos.addedByOwner(for: sides.map(byPath), known: known.map(byPath)))
        Self.fillFeed(&nights, profiles: await profiles, covers: await covers, links: own, friendPhotos: friendPhotos,
                      addedPhotos: added)
    }

    /// A night and its copies, as far as you can read them: the feed's own read of `nights` with their
    /// photos, so row level security decides (Only me, blocks, private accounts). `originals` are the
    /// ids of the nights the copies were made from. Empty when it couldn't be read: the nights then
    /// show their own photos, as before.
    private func fetchSharedSides(originals: [String]) async -> [SharedNight] {
        let ids = originals.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !ids.isEmpty else { return [] }
        struct Row: Decodable {
            struct Photo: Decodable { let url: String }
            let id: String
            let user_id: String
            let visibility: String?
            let tagged_from_night_id: String?
            let night_photos: [Photo]?
        }
        let list = ids.joined(separator: ",")
        guard let data = try? await call("/rest/v1/nights", params: [
            "or": "(id.in.(\(list)),tagged_from_night_id.in.(\(list)))",
            "select": "id,user_id,visibility,tagged_from_night_id,night_photos(url)",
            "order": "created_at.asc,id.asc",
            "night_photos.order": "created_at.asc",
        ]), let rows = try? decode([Row].self, data) else { return [] }
        return rows.filter { !isBlocked($0.user_id) }.map {
            SharedNight(id: $0.id, ownerId: $0.user_id, sourceId: $0.tagged_from_night_id, isPrivate: $0.visibility == "private",
                        stored: ($0.night_photos ?? []).map(\.url))
        }
    }

    /// The others' photos for your own night's page, signed, or nil when they couldn't be read (the
    /// page keeps what it shows). `originalId` is the night yours was made from, nil when it's yours.
    func fetchFriendPhotos(nightId: String, originalId: String?) async -> [String]? {
        let sides = await fetchSharedSides(originals: [originalId ?? nightId])
        guard let mine = sides.first(where: { $0.id.lowercased() == nightId.lowercased() }) else { return nil }
        return await signedFriendPhotos(for: [mine], known: sides)[nightId.lowercased()] ?? []
    }

    /// `storedFriendPhotos` with their links. One that can't be shown is left out.
    private func signedFriendPhotos(for nights: [SharedNight], known: [SharedNight]) async -> [String: [String]] {
        await signedPhotos(storedFriendPhotos(for: nights, known: known))
    }

    /// By lowercased night id.
    private func signedPhotos(_ stored: [String: [String]]) async -> [String: [String]] {
        guard !stored.isEmpty else { return [:] }
        let links = await resolveNightPhotoURLs(stored.values.flatMap { $0 })
        return stored.mapValues { $0.compactMap { links[$0] } }
    }

    private func byPath(_ night: SharedNight) -> SharedNight {
        func paths(_ stored: [String]) -> [String] {
            stored.compactMap { StorageObjectRef.ownedPath($0, bucket: nightPhotoBucket, base: base) }
        }
        return SharedNight(id: night.id, ownerId: night.ownerId, sourceId: night.sourceId, isPrivate: night.isPrivate,
                           photos: paths(night.photos), guests: paths(night.guests))
    }

    /// `SharedNightPhotos.others`, on each photo's path in our bucket (an older row holds the whole
    /// address), without photos added by someone you've blocked (a path starts with who added it).
    private func storedFriendPhotos(for nights: [SharedNight], known: [SharedNight]) -> [String: [String]] {
        SharedNightPhotos.others(for: nights.map(byPath), known: known.map(byPath)).mapValues { paths in
            paths.filter { !isBlocked($0.split(separator: "/").first.map(String.init)) }
        }
    }

    /// By lowercased id.
    private func feedProfiles(_ nights: [SBNight]) async -> [String: SBProfile] {
        var ids = Set(nights.map { $0.userId })
        for night in nights {
            for tag in night.nightTags ?? [] where tag.tagged == nil {
                if let id = tag.taggedUserId { ids.insert(id) }
            }
        }
        guard let data = try? await call("/rest/v1/public_profiles", params: [
            "id": "in.(\(ids.joined(separator: ",")))",
            "select": "id,username,display_name,avatar_url"
        ]), let rows = try? decode([SBProfile].self, data) else { return [:] }
        return Dictionary(rows.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { _, last in last })
    }

    /// The covers people chose, by lowercased night id, and those photos' stored URLs by photo id. Asked
    /// for on their own so a database without the column still serves the feed. `chosen` is nil when
    /// it couldn't tell.
    struct ChosenCovers {
        var chosen: [String: String]?
        /// The picks for the top, by lowercased night id. The first pick is the cover, so only a night
        /// with one is asked about.
        var picks: [String: [String]] = [:]
        var urlById: [String: String] = [:]
    }

    private func chosenCovers(_ nights: [SBNight]) async -> ChosenCovers {
        // Nights with no photos can't have one.
        let withPhotos = nights.filter { !($0.nightPhotos ?? []).isEmpty }
        guard !withPhotos.isEmpty, let chosen = await fetchCoverPhotoIds(nightIds: withPhotos.map(\.id)) else {
            return ChosenCovers()
        }
        let picks = await fetchTopPhotoIds(nightIds: Array(chosen.keys)) ?? [:]
        let marked = withPhotos.map { night in
            var night = night
            night.coverPhotoId = chosen[night.id.lowercased()]
            night.topPhotoIds = picks[night.id.lowercased()] ?? []
            return night
        }
        return ChosenCovers(chosen: chosen, picks: picks, urlById: await coverPhotoURLs(for: marked))
    }

    /// Covers are matched on the stored URLs, so before the signed links take their place. `friendPhotos`:
    /// the others' photos by lowercased night id, signed. `addedPhotos`: the ones a copy's owner added to
    /// the original, which are theirs but on another night, so with no id: never a chosen cover. Pure, for tests.
    static func fillFeed(_ nights: inout [SBNight], profiles: [String: SBProfile], covers: ChosenCovers,
                         links: [String: String], friendPhotos: [String: [String]] = [:],
                         addedPhotos: [String: [String]] = [:]) {
        for i in nights.indices {
            if let profile = profiles[nights[i].userId.lowercased()] {
                nights[i].users = SBProfileSlim(username: profile.username, avatarUrl: profile.avatarUrl)
            }
            if var tags = nights[i].nightTags {
                for t in tags.indices where tags[t].tagged == nil {
                    if let id = tags[t].taggedUserId, let profile = profiles[id.lowercased()] {
                        tags[t].tagged = SBProfileSlim(username: profile.username, avatarUrl: profile.avatarUrl)
                    }
                }
                nights[i].nightTags = tags
            }
            if let chosen = covers.chosen { nights[i].coverPhotoId = chosen[nights[i].id.lowercased()] }
            nights[i].topPhotoIds = covers.picks[nights[i].id.lowercased()] ?? []
        }
        applyCoverPhotoIds(&nights, urlById: covers.urlById)
        for i in nights.indices {
            // A row that doesn't point into our own bucket (security audit L4) isn't shown. One a friend
            // added is among `friendPhotos`.
            let owner = nights[i].userId
            nights[i].nightPhotos = nights[i].nightPhotos?.filter { StorageObjectRef.isNightPhoto($0.url, of: owner) }.compactMap { row in
                links[row.url].map { SBPhotoRow(url: $0, stopId: row.stopId, id: row.id) }
            }
            if let added = addedPhotos[nights[i].id.lowercased()] {
                nights[i].nightPhotos = (nights[i].nightPhotos ?? []) + added.map { SBPhotoRow(url: $0, stopId: nil) }
            }
            nights[i].friendPhotoURLs = friendPhotos[nights[i].id.lowercased()] ?? []
        }
    }

    // MARK: Engagement core (ranked feed, suggested follows, who was there)

    /// One page of the relevance-ranked feed from `ranked_feed`
    /// (supabase/migrations/20261212200000_engagement_core.sql), as the same `SBNight`s the
    /// chronological feed gives (author names and signed photo URLs filled the same way).
    ///
    /// - Ranked (`isRanked`): nights by people you follow from the last 30 days, at most 300,
    ///   best first; once 20261216165822_ranked_feed_own_nights.sql is applied, your own nights
    ///   are ranked in with them (#270). `scores` holds each night's `feed_score` (keys lowercased). The server
    ///   applies the same RLS as today's feed. A page shorter than `feedPageSize` means the
    ///   ranked nights are used up: to keep scrolling, page on with
    ///   `fetchFeed(followedIds:offset:)` and drop nights already shown (by id).
    /// - Not ranked: until the migration is applied (`Err.isMissingFunction`), this is exactly
    ///   today's chronological page, `fetchFeed(followedIds: fetchFollowedIds(), offset:)`.
    func fetchRankedFeed(offset: Int) async throws -> RankedFeedPage {
        guard isLoggedIn else { return RankedFeedPage(nights: [], scores: [:], isRanked: false) }
        do {
            let data = try await call("/rest/v1/rpc/ranked_feed", method: "POST",
                                      body: ["p_offset": max(offset, 0), "p_limit": SupabaseAPI.feedPageSize])
            var nights = try decode([SBNight].self, data).filter { !isBlocked($0.userId) }
            for i in nights.indices {
                nights[i].nightTags = nights[i].nightTags?.filter { !isBlocked($0.taggedUserId) }
            }
            let rows = (try? JSONDecoder().decode([RankedFeedScore].self, from: data)) ?? []
            var scores: [String: Double] = [:]
            for row in rows where scores[row.id.lowercased()] == nil { scores[row.id.lowercased()] = row.feedScore }
            await enrichFeed(&nights)
            return RankedFeedPage(nights: nights, scores: scores, isRanked: true,
                                  serverCount: rows.isEmpty ? nil : rows.count)
        } catch let error as Err where error.isMissingFunction {
            let followed = try await fetchFollowedIds()
            return RankedFeedPage(nights: try await fetchFeed(followedIds: followed, offset: offset),
                                  scores: [:], isRanked: false)
        }
    }

    // MARK: Map

    /// Nights for the places map, each with its stops and their coordinates.
    /// `friends == false` is nights whose `user_id` is the signed-in user; `true` is nights
    /// of the people they follow (`follows.follower_id = me`). Scoped by owner, newest 300
    /// nights, never the whole `stops` table.
    /// Throws an HTTP error whose `isMissingColumn` is true while the stop_coordinates migration is unapplied.
    /// `named` fills in each friend's username, from `public_profiles`.
    func fetchMapNights(friends: Bool, named: Bool = true) async throws -> [SBNight] {
        guard let uid = userId else { return [] }
        let most = 300
        let owners: [String]
        if friends {
            let ids = try await fetchFollowedIds()
            guard !ids.isEmpty else { return [] }
            owners = chunked(ids, size: SupabaseAPI.maxAuthorsPerRequest).map { "in.(\($0.joined(separator: ",")))" }
        } else {
            owners = ["eq.\(uid)"]
        }
        var nights: [SBNight] = []
        for owner in owners {
            let data = try await call("/rest/v1/nights", params: [
                "user_id": owner,
                // No `users(username)` here: `clip_takes` links nights to users a second way, so the
                // server can't tell which one is meant (PGRST201) and refuses the whole read.
                "select": "id,user_id,title,person,date,score,created_at,"
                    + "stops(name,category,subtype,area,highlight,sort_order,time_minutes,latitude,longitude)",
                "order": "created_at.desc",
                "limit": "\(most)"
            ])
            nights += try decode([SBNight].self, data)
        }
        if owners.count > 1 {
            nights = Array(nights.sorted { $0.createdAt > $1.createdAt }.prefix(most))
        }
        guard friends, named, !nights.isEmpty else { return nights }
        let names = await publicProfiles(ids: nights.map(\.userId))
        for i in nights.indices {
            guard let p = names[nights[i].userId.lowercased()] else { continue }
            nights[i].users = SBProfileSlim(username: p.username, avatarUrl: p.avatarUrl)
        }
        return nights
    }

    // MARK: One night (lore://night/<id>)

    /// One night by id, for the screen a night link opens (docs/night-link.md). Its owner, their
    /// followers and the people tagged get the whole night: the same read as a feed card's, so row
    /// level security decides (followers, tags, private nights and accounts, blocks either way).
    /// Anyone else signed in gets the public version from `public_night`. Nil for a private,
    /// blocked or deleted night, and for every night that isn't theirs to see while the server
    /// has no `public_night` function: it doesn't say why, and neither does the app.
    func fetchLinkedNight(id: String) async throws -> LinkedNight? {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return nil }
        let data = try await call("/rest/v1/nights", params: [
            "id": "eq.\(id)",
            "select": "*,stops(*),night_tags(tagged_user_id)"
        ])
        guard let night = try decode([SBNight].self, data).first else {
            return try await fetchPublicNight(id: id)
        }
        guard !isBlocked(night.userId) else { return nil }
        let tagged = (night.nightTags ?? []).compactMap(\.taggedUserId).filter { !isBlocked($0) }
        let profiles = await publicProfiles(ids: [night.userId] + tagged)
        // Only the owner shares, and the link names only people with public accounts, so only
        // the owner needs to know who is private.
        var publicIds: Set<String> = []
        if night.userId.lowercased() == userId?.lowercased() {
            publicIds = await publicAccountIds([night.userId] + tagged)
        }
        return LinkedNight(night: night, taggedIds: tagged, profiles: profiles, publicIds: publicIds)
    }

    /// The public version of a night, for someone signed in who isn't tagged on it and doesn't
    /// follow its owner: what the public page shows, and nothing more (no ratings, takes or
    /// photos). Nil when the server returns nothing, or has no `public_night` function yet.
    private func fetchPublicNight(id: String) async throws -> LinkedNight? {
        let data: Data
        do {
            data = try await call("/rest/v1/rpc/public_night", method: "POST", body: ["p_night": id])
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
        // One object, or null. A set of rows ([] or [{…}]) is read too.
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != "null" else { return nil }
        let found: SBPublicNight?
        if text.hasPrefix("[") {
            found = try decode([SBPublicNight].self, data).first
        } else {
            found = try decode(SBPublicNight.self, data)
        }
        guard let night = found, !isBlocked(night.userId),
              night.id.lowercased() == id.lowercased() else { return nil }
        return LinkedNight(publicNight: night, blockedIds: blockedIds)
    }

    /// Which of these accounts (lowercased ids) are public, from `friend_profile`. An account
    /// it can't vouch for (no answer, no such function, blocked, no `is_private`) is left out,
    /// so it is treated as private.
    private func publicAccountIds(_ ids: [String]) async -> Set<String> {
        struct Row: Decodable { let is_private: Bool? }
        var out: Set<String> = []
        for id in Set(ids.map { $0.lowercased() }) {
            guard let data = try? await call("/rest/v1/rpc/friend_profile", method: "POST",
                                             body: ["p_user_id": id]),
                  let row = (try? JSONDecoder().decode([Row].self, from: data))?.first,
                  row.is_private == false else { continue }
            out.insert(id)
        }
        return out
    }

    // MARK: Stats

    /// Every night the signed-in user has logged, newest first, with its stops.
    /// Feeds profile stats and the year in review; no photos, no author join.
    func fetchMyNights() async throws -> [SBNight] {
        guard let uid = userId else { return [] }
        return try await callForAllRows(SBNight.self, "/rest/v1/nights",
                                        params: ["user_id": "eq.\(uid)", "select": "*,stops(*)"],
                                        order: "date.desc,id.desc")
    }

    /// A few of your own nights (`fetchMyNights`) with what a feed card shows too: your name, the
    /// photos, signed, and the cover. A part that can't be read is left out.
    func withCardDetails(_ nights: [SBNight]) async -> [SBNight] {
        guard !nights.isEmpty else { return [] }
        var out = nights
        if let rows = try? await fetchNightPhotoRows(nightIds: out.map(\.id), withStops: true) {
            for i in out.indices {
                let id = out[i].id.lowercased()
                out[i].nightPhotos = rows.filter { $0.nightId.lowercased() == id }
                    .map { SBPhotoRow(url: $0.url, stopId: $0.stopId, id: $0.id) }
            }
        }
        await enrichFeed(&out)
        return out
    }
}
