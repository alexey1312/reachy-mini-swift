#if DEBUG
    import Foundation
    import ReachyKit
    @testable import ReachyUI
    import Testing

    /// Guideline 1.2's three things on the web apps' list (ADR 0006, decision 4):
    /// the notice before anything is listed, Report, and Hide — all three the Python
    /// store's own, over one list of hidden authors.
    @MainActor
    @Suite("JS apps moderation", .timeLimit(.minutes(1)))
    struct JSAppsModerationTests {
        /// Its own suite name per test: `swift test --parallel` shares one
        /// `UserDefaults` table.
        private func moderation() throws -> (AppModeration, UserDefaults) {
            let defaults = try #require(UserDefaults(suiteName: "JSAppsModerationTests.\(UUID().uuidString)"))
            return (AppModeration(store: AppModerationStore(defaults: defaults)), defaults)
        }

        /// The catalogue's three fixtures, by `pollen-robotics`, `tfrere` and
        /// `someone`, on a model that reads and writes `moderation` and nothing else.
        private func list(_ moderation: AppModeration) -> JSAppsPrototypeModel {
            .preview(moderation: moderation)
        }

        @Test("the list draws no app until the web apps' notice is agreed to")
        func noticeGatesTheList() throws {
            let (moderation, defaults) = try moderation()
            let model = list(moderation)

            #expect(model.showsCommunityNotice)
            #expect(model.visibleApps.isEmpty)
            #expect(model.apps.count == JSApp.previewCatalogue.count)

            moderation.accept(.webApps)

            #expect(!model.showsCommunityNotice)
            #expect(model.visibleApps == JSApp.previewCatalogue)
            #expect(AppModeration(store: AppModerationStore(defaults: defaults)).hasAccepted(.webApps))
        }

        /// Discover's notice says nothing about a sign-in handed to a page, so an
        /// agreement to it is not an agreement to the web apps.
        @Test("an agreement in front of Discover does not list the web apps")
        func discoverAgreementIsNotEnough() throws {
            let (moderation, _) = try moderation()
            moderation.acceptNotice()

            #expect(list(moderation).showsCommunityNotice)
            #expect(list(moderation).visibleApps.isEmpty)
        }

        /// The web apps' notice says everything Discover's says, and agreeing to
        /// Discover's afterwards must not drop the record back.
        @Test("the web apps' agreement covers Discover, and Discover's cannot undo it")
        func webAgreementCoversDiscover() throws {
            let (moderation, _) = try moderation()
            moderation.accept(.webApps)
            #expect(moderation.hasAcceptedNotice)

            moderation.acceptNotice()

            #expect(moderation.hasAccepted(.webApps))
            #expect(!list(moderation).showsCommunityNotice)
        }

        @Test("hiding an author takes their web apps out of the list, and says so")
        func hidingLeavesTheList() throws {
            let (moderation, _) = try moderation()
            moderation.accept(.webApps)
            let model = list(moderation)
            #expect(!model.hidesSomeApps)

            moderation.hideAuthor(of: .previewPuppet)

            #expect(model.visibleApps == [.previewTelepresence, .previewHelloWorld])
            #expect(model.hidesSomeApps)
            #expect(moderation.hiddenAuthors == ["someone"])

            moderation.unhide(author: "someone")

            #expect(model.visibleApps == JSApp.previewCatalogue)
            #expect(!model.hidesSomeApps)
        }

        /// One list of hidden authors for both catalogues: the person who wrote a web
        /// app is the person who wrote their Python apps.
        @Test("an author hidden in Discover is hidden from the web apps too")
        func discoverHidingReachesTheList() throws {
            let (moderation, _) = try moderation()
            moderation.accept(.webApps)
            let chess = RobotApp.preview(name: "chess-coach", author: "someone")

            moderation.hideAuthor(of: chess)

            #expect(!list(moderation).visibleApps.contains(.previewPuppet))
            #expect(moderation.isHidden(JSApp.previewPuppet))
        }

        /// The sentence and the way back belong to a list the reader has agreed to
        /// see. Before that, the notice is all there is.
        @Test("the hidden apps' sentence waits for the notice")
        func hiddenSentenceWaitsForTheNotice() throws {
            let (moderation, _) = try moderation()
            moderation.hide(author: "someone")

            #expect(!list(moderation).hidesSomeApps)
        }

        @Test("a row's menu reports through the Hub and hides through the shared list")
        func rowMenuWiring() throws {
            let (moderation, _) = try moderation()
            let actions = AppModerationActions(app: .previewPuppet, moderation: moderation)

            #expect(actions.reportURL == HubSpacePage.reportURL(for: "someone/puppet-js"))
            #expect(actions.reportURL?.absoluteString == "https://huggingface.co/spaces/someone/puppet-js?report=true")
            let hide = try #require(actions.hide)

            hide()

            #expect(moderation.hiddenAuthors == ["someone"])
        }

        /// A web app is never installed, so the Python store's refusal for an
        /// installed row does not apply. What remains is the author.
        @Test("a web app with no author is reported, and offers no hide")
        func noAuthorNoHide() throws {
            let (moderation, _) = try moderation()
            let anonymous = JSApp(id: "someone/mystery", title: "Mystery")

            let actions = AppModerationActions(app: anonymous, moderation: moderation)

            #expect(actions.reportURL != nil)
            #expect(actions.hide == nil)
            #expect(!moderation.canHideAuthor(of: anonymous))
            moderation.hideAuthor(of: anonymous)
            #expect(moderation.hiddenAuthors.isEmpty)
            #expect(!moderation.isHidden(anonymous))
        }

        /// A preview must render the state it was handed, whatever somebody agreed to
        /// on the simulator the suite runs on.
        @Test("a preview agrees to every notice unless it asks for the notice")
        func previewAgreesToEverything() {
            #expect(AppModeration.preview().hasAccepted(.webApps))
            #expect(!AppModeration.preview(noticeAccepted: false).hasAccepted(.communityApps))
            #expect(!JSAppsPrototypeModel.preview().showsCommunityNotice)
        }
    }
#endif
