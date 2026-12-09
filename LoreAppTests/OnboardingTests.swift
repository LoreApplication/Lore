import XCTest
@testable import LoreApp

/// The first-run flag is stored per account in `UserDefaults.standard`, keyed by
/// the signed-in user id (`sb.uid`). These tests point `sb.uid` at throwaway ids
/// and put every key they touch back afterwards, so the host app's session and
/// any real account's flag are left as they were.
final class OnboardingTests: XCTestCase {

    private let uidKey = "sb.uid"
    private var savedUid: Any?
    private var touchedKeys: [String] = []
    private var savedValues: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        savedUid = UserDefaults.standard.object(forKey: uidKey)
    }

    override func tearDown() {
        let defaults = UserDefaults.standard
        for key in touchedKeys {
            if let value = savedValues[key] {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        if let savedUid = savedUid {
            defaults.set(savedUid, forKey: uidKey)
        } else {
            defaults.removeObject(forKey: uidKey)
        }
        touchedKeys = []
        savedValues = [:]
        super.tearDown()
    }

    /// Signs in as `uid` for the flag's purposes only, remembering the flag key's old value.
    private func actAs(_ uid: String?) {
        let flagKey = "onboardingDone.\(uid ?? "")"
        if !touchedKeys.contains(flagKey) {
            touchedKeys.append(flagKey)
            savedValues[flagKey] = UserDefaults.standard.object(forKey: flagKey)
            UserDefaults.standard.removeObject(forKey: flagKey)
        }
        if let uid = uid {
            UserDefaults.standard.set(uid, forKey: uidKey)
        } else {
            UserDefaults.standard.removeObject(forKey: uidKey)
        }
    }

    func testFreshAccountHasNotOnboarded() {
        actAs("test-\(UUID().uuidString)")
        XCTAssertFalse(Onboarding.isDone)
    }

    func testMarkDoneSticks() {
        actAs("test-\(UUID().uuidString)")
        Onboarding.markDone()
        XCTAssertTrue(Onboarding.isDone)
        Onboarding.markDone()
        XCTAssertTrue(Onboarding.isDone, "marking twice is harmless")
    }

    func testFlagIsPerAccount() {
        let first = "test-\(UUID().uuidString)"
        let second = "test-\(UUID().uuidString)"
        actAs(first)
        Onboarding.markDone()
        actAs(second)
        XCTAssertFalse(Onboarding.isDone, "a second account on the same phone still gets the intro")
        actAs(first)
        XCTAssertTrue(Onboarding.isDone)
    }

    // MARK: Steps

    func testStepsRunLoreLogFriendsThenFinish() {
        XCTAssertEqual(OnboardingView.Step.allCases, [.lore, .log, .friends])
        XCTAssertEqual(OnboardingView.Step.allCases.map { $0.rawValue }, [0, 1, 2])
        // `advance()` finishes when there is no next step, and the first step has no back.
        XCTAssertNil(OnboardingView.Step(rawValue: OnboardingView.Step.friends.rawValue + 1))
        XCTAssertNil(OnboardingView.Step(rawValue: OnboardingView.Step.lore.rawValue - 1))
    }

    func testEachButtonNamesWhereItGoes() {
        let steps = OnboardingView.Step.allCases
        // Every step but the last moves on ("… →"); the last one lands on the feed.
        for step in steps.dropLast() {
            XCTAssertTrue(step.action.hasSuffix("→"), "\(step) should point at the next step")
        }
        XCTAssertFalse(OnboardingView.Step.friends.action.contains("→"))
        XCTAssertTrue(OnboardingView.Step.friends.action.localizedCaseInsensitiveContains("feed"))
        // The middle button names the step it opens.
        XCTAssertTrue(OnboardingView.Step.log.action.hasPrefix(OnboardingView.Step.friends.title))
        for step in steps {
            XCTAssertFalse(step.title.isEmpty)
            XCTAssertFalse(step.sub.isEmpty)
        }
        XCTAssertEqual(Set(steps.map { $0.title }).count, steps.count)
    }
}
