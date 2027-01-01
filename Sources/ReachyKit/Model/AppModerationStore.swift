import Foundation

/// What a reader decided about apps written by strangers, on this device: whose
/// apps to leave out, and which version of the notice about them they agreed to.
///
/// App Review guideline 1.2 asks three things of a store that lists other people's
/// work — a way to report it, a way to block its author, and an agreement before
/// any of it is shown (`docs/adr/0006-js-apps.md`, decision 4). Reporting needs no
/// state: it is the Hub's own form (`HubSpacePage.reportURL`). The other two live
/// here, under keys of their own beside `PinnedAppStore`'s.
///
/// **Not per robot**, unlike a pin. A pin says what one robot is for; an author the
/// reader would rather not see is a fact about the reader, and stays hidden on the
/// next robot too. **Not synced** either: the list never leaves the device, which
/// the privacy policy's "your preferences" already covers.
public struct AppModerationStore {
    /// The notices a reader agrees to, oldest first, and their versions.
    ///
    /// **Each notice says everything the notices before it say**, so an agreement
    /// to a later one covers an earlier one, and the store keeps one number: the
    /// latest version agreed to. Add a case when a notice comes to say something
    /// materially new, so that an agreement to the older text asks again. A copy
    /// edit adds nothing.
    public enum Notice: Int, Sendable, CaseIterable, Comparable {
        /// Discover's notice: apps by strangers, which run on the robot.
        case communityApps = 1
        /// The notice in front of the web apps (ADR 0006, decision 4). It says what
        /// `communityApps` says, and that a web app also receives a Hugging Face
        /// sign-in. Only the web apps' list asks for it, so a build that lists no
        /// web apps asks nobody to agree again.
        case webApps = 2

        public static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    static let hiddenAuthorsKey = "ReachyKit.hiddenAppAuthors"
    static let noticeKey = "ReachyKit.communityAppsNoticeVersion"

    static let grantedWebAppsKey = "ReachyKit.webAppsGrantedSignIn"

    private let defaults: UserDefaults

    /// Injectable for the reason `PinnedAppStore` is: `swift test --parallel` runs
    /// suites concurrently against one `UserDefaults` table.
    public init(defaults: UserDefaults = KnownRobots.defaults) {
        self.defaults = defaults
    }

    /// Hub user names, in the order they were hidden — which is the order the list
    /// of them reads in, so the one hidden by mistake a moment ago is at the end.
    public var hiddenAuthors: [String] {
        defaults.stringArray(forKey: Self.hiddenAuthorsKey) ?? []
    }

    public func hide(_ author: String) {
        var authors = hiddenAuthors
        guard !author.isEmpty, !authors.contains(author) else { return }
        authors.append(author)
        defaults.set(authors, forKey: Self.hiddenAuthorsKey)
    }

    public func unhide(_ author: String) {
        let authors = hiddenAuthors.filter { $0 != author }
        defaults.set(authors.isEmpty ? nil : authors, forKey: Self.hiddenAuthorsKey)
    }

    /// Whether the agreement on record covers `notice`. A reader who never agreed
    /// reads as version 0, which is older than any notice.
    public func hasAccepted(_ notice: Notice) -> Bool {
        defaults.integer(forKey: Self.noticeKey) >= notice.rawValue
    }

    /// The latest notice the reader agreed to, or `nil` when they agreed to none.
    /// A version written by a newer build reads as the latest notice this build
    /// knows.
    public var acceptedNotice: Notice? {
        Notice.allCases.last(where: hasAccepted)
    }

    /// Never lowers the record. An agreement to Discover's notice after the web
    /// apps' one must not make the web apps ask again.
    public func accept(_ notice: Notice) {
        guard !hasAccepted(notice) else { return }
        defaults.set(notice.rawValue, forKey: Self.noticeKey)
    }

    /// The web apps that the reader agreed to hand the sign-in to, one agreement for
    /// each app and each account (App Review guideline 4.7.3: "in each instance"). Each
    /// entry is `account/owner/name`: another account shares another name and another
    /// profile, so it is asked again.
    public var grantedWebApps: Set<String> {
        Set(defaults.stringArray(forKey: Self.grantedWebAppsKey) ?? [])
    }

    public func grantSignIn(toWebApp id: String, of account: String) {
        defaults.set(
            grantedWebApps.union([Self.grant(toWebApp: id, of: account)]).sorted(),
            forKey: Self.grantedWebAppsKey
        )
    }

    public static func grant(toWebApp id: String, of account: String) -> String {
        "\(account)/\(id)"
    }
}
