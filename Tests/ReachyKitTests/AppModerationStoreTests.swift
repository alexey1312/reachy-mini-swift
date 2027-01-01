import Foundation
import ReachyJSON
@testable import ReachyKit
import Testing

@Suite("AppModerationStore")
struct AppModerationStoreTests {
    /// Its own suite name per test: `swift test --parallel` runs suites concurrently and
    /// `UserDefaults.standard` is one table shared by all of them.
    private func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "AppModerationStoreTests.\(UUID().uuidString)"))
    }

    @Test("a reader who has done nothing has hidden nobody and agreed to nothing")
    func startsEmpty() throws {
        let store = try AppModerationStore(defaults: makeDefaults())

        #expect(store.hiddenAuthors.isEmpty)
        #expect(store.acceptedNotice == nil)
        for notice in AppModerationStore.Notice.allCases {
            #expect(!store.hasAccepted(notice))
        }
    }

    /// The order is the list's reading order, so the author hidden by mistake a
    /// moment ago is the last row rather than somewhere in a sorted list.
    @Test("hidden authors keep the order they were hidden in, once each")
    func keepsOrderOnce() throws {
        let store = try AppModerationStore(defaults: makeDefaults())
        store.hide("someone")
        store.hide("another")
        store.hide("someone")
        store.hide("")

        #expect(store.hiddenAuthors == ["someone", "another"])
    }

    @Test("a hidden author survives a second store over the same defaults")
    func hidingPersists() throws {
        let defaults = try makeDefaults()
        AppModerationStore(defaults: defaults).hide("someone")

        #expect(AppModerationStore(defaults: defaults).hiddenAuthors == ["someone"])
    }

    @Test("unhiding the last author removes the record rather than storing an empty list")
    func unhidingClears() throws {
        let defaults = try makeDefaults()
        let store = AppModerationStore(defaults: defaults)
        store.hide("someone")
        store.hide("another")

        store.unhide("someone")
        #expect(store.hiddenAuthors == ["another"])

        store.unhide("another")
        #expect(store.hiddenAuthors.isEmpty)
        #expect(defaults.object(forKey: AppModerationStore.hiddenAuthorsKey) == nil)
    }

    @Test("an agreement is remembered across stores")
    func agreementPersists() throws {
        let defaults = try makeDefaults()
        AppModerationStore(defaults: defaults).accept(.communityApps)

        #expect(AppModerationStore(defaults: defaults).hasAccepted(.communityApps))
        #expect(AppModerationStore(defaults: defaults).acceptedNotice == .communityApps)
    }

    /// The whole reason the record is a version and not a flag: a notice that comes
    /// to say something new — a web app being handed a token — is read again.
    @Test("an agreement to Discover's notice does not cover the web apps' notice")
    func olderAgreementAsksAgain() throws {
        let defaults = try makeDefaults()
        let store = AppModerationStore(defaults: defaults)
        store.accept(.communityApps)

        #expect(store.hasAccepted(.communityApps))
        #expect(!store.hasAccepted(.webApps))
    }

    /// The web apps' notice says everything Discover's does, so agreeing to it is
    /// agreeing to both.
    @Test("an agreement to the web apps' notice covers Discover's")
    func laterAgreementCoversEarlier() throws {
        let store = try AppModerationStore(defaults: makeDefaults())
        store.accept(.webApps)

        #expect(store.hasAccepted(.communityApps))
        #expect(store.hasAccepted(.webApps))
    }

    /// Discover asks for version 1 and the web apps for version 2. A reader who
    /// agreed in front of the web apps and then meets Discover's own notice path
    /// must not drop back to 1, or the web apps would ask again.
    @Test("agreeing to an earlier notice never lowers the record")
    func neverLowers() throws {
        let defaults = try makeDefaults()
        let store = AppModerationStore(defaults: defaults)
        store.accept(.webApps)

        store.accept(.communityApps)

        #expect(store.acceptedNotice == .webApps)
        #expect(defaults.integer(forKey: AppModerationStore.noticeKey) == AppModerationStore.Notice.webApps.rawValue)
    }

    /// A newer build may add a notice this one does not know. Its agreement covers
    /// every notice here, and nothing here may rewrite it.
    @Test("a version from a newer build reads as the latest notice known")
    func newerVersionReadsAsLatest() throws {
        let defaults = try makeDefaults()
        defaults.set(99, forKey: AppModerationStore.noticeKey)
        let store = AppModerationStore(defaults: defaults)

        store.accept(.webApps)

        #expect(store.acceptedNotice == .webApps)
        #expect(defaults.integer(forKey: AppModerationStore.noticeKey) == 99)
    }

    /// App Review guideline 4.7.3 asks for consent "in each instance", so a grant names
    /// one app and one account.
    @Test("a sign-in granted to one web app covers no other app and no other account")
    func webAppGrants() throws {
        let defaults = try makeDefaults()
        AppModerationStore(defaults: defaults).grantSignIn(toWebApp: "someone/arcade", of: "fan")

        let grants = AppModerationStore(defaults: defaults).grantedWebApps

        #expect(grants.contains(AppModerationStore.grant(toWebApp: "someone/arcade", of: "fan")))
        #expect(!grants.contains(AppModerationStore.grant(toWebApp: "someone/quiz", of: "fan")))
        #expect(!grants.contains(AppModerationStore.grant(toWebApp: "someone/arcade", of: "other")))
    }
}

@Suite("HubSpacePage")
struct HubSpacePageTests {
    @Test("a store card links to its Space and to the Hub's report form for it")
    func storeCardLinks() {
        let app = RobotApp.preview(name: "chess-coach", author: "someone")

        #expect(app.spaceURL?.absoluteString == "https://huggingface.co/spaces/someone/chess-coach")
        #expect(app.reportURL?.absoluteString == "https://huggingface.co/spaces/someone/chess-coach?report=true")
    }

    /// An installed app whose metadata the daemon lost carries only its entry
    /// point. A link guessed from that would point at somebody else's Space.
    @Test("an app with no Space id links nowhere")
    func noSpaceNoLinks() throws {
        let app = try JSONCodec.daemon.decode(
            RobotApp.self,
            from: Data(#"{"name": "reachy_mini_dance", "source_kind": "installed", "extra": {}}"#.utf8)
        )

        #expect(app.spaceID == nil)
        #expect(app.spaceURL == nil)
        #expect(app.reportURL == nil)
    }

    @Test("the web catalogue builds the same two links")
    func webAppsAgree() {
        let app = JSApp(id: "someone/chess-coach", title: "Chess Coach")

        #expect(app.cardURL == RobotApp.preview(name: "chess-coach", author: "someone").spaceURL)
        #expect(app.reportURL == RobotApp.preview(name: "chess-coach", author: "someone").reportURL)
    }
}
