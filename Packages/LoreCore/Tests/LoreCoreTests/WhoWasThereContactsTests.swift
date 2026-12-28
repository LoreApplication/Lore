import XCTest
@testable import LoreCore

/// "From contacts" on "Who was there?": what a picked contact becomes, how their name joins the
/// typed person, and the invite text.
final class WhoWasThereContactsTests: XCTestCase {

    private let sam = SBFriend(id: "sam-id", username: "sam.k", displayName: "Sam", avatarUrl: nil)
    private let jo = SBFriend(id: "jo-id", username: "jo_r", displayName: nil, avatarUrl: nil)

    // MARK: Tag, follow or invite

    func testTheServerDoesNotNeedAFollowToTag() {
        // night_tags_insert: tagged_by = you and the night is yours. No follow check.
        XCTAssertFalse(nightTagNeedsFollow)
    }

    func testSomeoneYouFollowIsTagged() {
        XCTAssertEqual(contactPickOutcome(name: "Sam", account: sam, followedIds: ["sam-id"]),
                       .tag(sam, following: true))
    }

    func testAnAccountYouDontFollowIsAskedAboutNeverTagged() {
        let outcome = contactPickOutcome(name: "Jo", account: jo, followedIds: ["sam-id"])
        XCTAssertEqual(outcome, .confirm(jo, name: "Jo"))
        let applied = applyingContactPicks([outcome], person: "Mom", tagged: [])
        XCTAssertTrue(applied.tagged.isEmpty)
        XCTAssertEqual(applied.person, "Mom", "nor on by name until you've answered")
    }

    func testTheQuestionSaysWhoseAccountItIs() {
        XCTAssertEqual(contactMatchTitle(" Jo "), "Is this Jo?")
        XCTAssertEqual(contactMatchTitle(""), "Is this them?")
        XCTAssertEqual(contactMatchDetail(sam), "Sam · @sam.k has this number on Lore.")
        XCTAssertEqual(contactMatchDetail(jo), "@jo_r has this number on Lore.")
    }

    func testIfTaggingNeededAFollowTheyWouldGetAFollowChipInstead() {
        XCTAssertEqual(contactPickOutcome(name: "Jo", account: jo, followedIds: [], tagNeedsFollow: true),
                       .follow(jo, name: "Jo"))
        XCTAssertEqual(contactPickOutcome(name: "Sam", account: sam, followedIds: ["sam-id"],
                                          tagNeedsFollow: true),
                       .tag(sam, following: true), "following already makes them taggable")
    }

    func testSomeoneNotOnLoreIsInvited() {
        XCTAssertEqual(contactPickOutcome(name: "Maya", account: nil, followedIds: ["sam-id"]),
                       .invite(name: "Maya"))
    }

    // MARK: The name a contact goes by

    func testNicknameThenFirstNameThenFirstWordOfFullName() {
        XCTAssertEqual(contactShortName(nickname: "Mo", givenName: "Maureen", fullName: "Maureen Hill"), "Mo")
        XCTAssertEqual(contactShortName(nickname: " ", givenName: "Maureen", fullName: "Maureen Hill"), "Maureen")
        XCTAssertEqual(contactShortName(nickname: "", givenName: "", fullName: "Maureen Hill"), "Maureen")
        XCTAssertEqual(contactShortName(nickname: "", givenName: "", fullName: ""), "")
    }

    func testNameSpacesAreTidied() {
        XCTAssertEqual(contactShortName(nickname: "  Big   Mo ", givenName: "", fullName: ""), "Big Mo")
    }

    // MARK: Joining names into the typed person

    func testJoinedNamesUseTheSameJoinsAsPersonFromNames() {
        XCTAssertEqual(joinedPersonNames([]), "")
        XCTAssertEqual(joinedPersonNames(["Sam"]), personFromNames(["Sam"]))
        XCTAssertEqual(joinedPersonNames(["Sam", "Maya"]), personFromNames(["Sam", "Maya"]))
        XCTAssertEqual(joinedPersonNames(["Sam", "Nia", "Maya"]), "Sam, Nia and Maya")
        XCTAssertEqual(joinedPersonNames(["Sam", "Nia", "Devin", "Maya"]), "Sam, Nia, Devin and Maya",
                       "never 'and 2 more': the typed person is the only record of someone not on Lore")
    }

    func testPersonNamesSplitsWhereNamesAreJoined() {
        XCTAssertEqual(personNames("Sam, Nia and Maya"), ["Sam", "Nia", "Maya"])
        XCTAssertEqual(personNames("Mom & Dad"), ["Mom", "Dad"])
        XCTAssertEqual(personNames("the crew"), ["the crew"])
        XCTAssertEqual(personNames("Anderson"), ["Anderson"], "'and' inside a name is not a join")
        XCTAssertEqual(personNames("  "), [])
    }

    func testAddingANameToAnEmptyPersonWithNoTags() {
        XCTAssertEqual(personAdding("Maya", typed: "", taggedNames: []), "Maya")
    }

    func testAddingANameToTypedText() {
        XCTAssertEqual(personAdding("Maya", typed: "Mom", taggedNames: []), "Mom and Maya")
        XCTAssertEqual(personAdding("Maya", typed: "Mom and Dad", taggedNames: []), "Mom, Dad and Maya")
        XCTAssertEqual(personAdding("Maya", typed: "the crew", taggedNames: ["Sam"]), "the crew and Maya",
                       "typed text already wins over tags, so tags aren't pulled in")
    }

    func testAddingANameWhenOnlyTagsAreShownKeepsTheTaggedNames() {
        // resolvedPerson: a typed name wins over tags, so the tags go in first.
        let person = personAdding("Maya", typed: "", taggedNames: ["Sam", "Nia"])
        XCTAssertEqual(person, "Sam, Nia and Maya")
        XCTAssertEqual(resolvedPerson(typed: person, taggedNames: ["Sam", "Nia"]), "Sam, Nia and Maya")
    }

    func testANameAlreadyThereIsNotAddedTwice() {
        XCTAssertEqual(personAdding("maya", typed: "Mom and Maya", taggedNames: []), "Mom and Maya")
        XCTAssertEqual(personAdding("Sam", typed: "", taggedNames: ["Sam"]), "",
                       "already shown through the tag, so nothing is typed")
    }

    func testABlankNameChangesNothing() {
        XCTAssertEqual(personAdding("  ", typed: "Mom", taggedNames: []), "Mom")
        XCTAssertEqual(personAdding("", typed: "", taggedNames: ["Sam"]), "")
    }

    // MARK: Applying picks to the screen

    func testApplyingTagsOnLorePeopleAndNamesEveryoneElse() {
        let outcomes: [ContactPickOutcome] = [.invite(name: "Maya"), .tag(jo, following: false),
                                              .tag(sam, following: true)]
        let applied = applyingContactPicks(outcomes, person: "", tagged: [])
        XCTAssertEqual(applied.tagged.map(\.id), ["jo-id", "sam-id"])
        XCTAssertEqual(applied.person, "jo_r, Sam and Maya",
                       "tags go first, by display name or else username, then the invited name")
    }

    func testApplyingNeverTagsSomeoneTwice() {
        let applied = applyingContactPicks([.tag(sam, following: true)], person: "", tagged: [sam])
        XCTAssertEqual(applied.tagged, [sam])
        XCTAssertEqual(applied.person, "", "a tag alone leaves the typed person to resolvedPerson")
    }

    func testApplyingAFollowChipPutsTheirNameInThePerson() {
        let applied = applyingContactPicks([.follow(jo, name: "Jo")], person: "Mom", tagged: [])
        XCTAssertTrue(applied.tagged.isEmpty)
        XCTAssertEqual(applied.person, "Mom and Jo")
    }

    func testApplyingSeveralInvitesKeepsEveryName() {
        let applied = applyingContactPicks([.invite(name: "Maya"), .invite(name: "Leo"), .invite(name: "")],
                                           person: "", tagged: [])
        XCTAssertEqual(applied.person, "Maya and Leo")
    }

    // MARK: Invite text

    func testInviteButtonTitle() {
        XCTAssertEqual(contactInviteTitle("Maya"), "Invite Maya to Lore")
        XCTAssertEqual(contactInviteTitle(" "), "Invite them to Lore")
    }

    func testContactInviteOpensOnTheirNameAndCarriesTheCodeAndLink() {
        let action = contactInviteAction(code: "AB12CD", name: "Maya")
        XCTAssertEqual(action, .share(message: "Hey Maya! " + Invite.message(code: "AB12CD")))
        guard case .share(let message) = action else { return XCTFail("expected a share") }
        XCTAssertTrue(message.hasPrefix("Hey Maya! Join me on Lore"))
        XCTAssertTrue(message.contains("Tap my link to join:"))
        XCTAssertFalse(message.lowercased().contains("invite code"))
        XCTAssertTrue(message.hasSuffix(Invite.link(code: "AB12CD")))
    }

    func testContactInviteWithoutANameIsTheUsualInvite() {
        XCTAssertEqual(contactInviteAction(code: "AB12CD", name: ""), inviteShareAction(code: "AB12CD"))
    }

    func testContactInviteWithoutACodeSaysSoLikeEveryInvite() {
        XCTAssertEqual(contactInviteAction(code: nil, name: "Maya"), .failed(inviteCodeMissingMessage))
        XCTAssertEqual(contactInviteAction(code: " ", name: "Maya"), .failed("Couldn't load your invite code. Try again."))
    }
}
