import Foundation

/// Which version of the notice about Pollen's Space the reader agreed to, on this device.
///
/// Generate sends the reader's idea to a third party's Space, and that Space hands it
/// to an AI provider and puts each avatar in a public gallery. The editor says so once,
/// before the first use, and asks again when the notice comes to say something
/// materially new: bump ``version`` then, as `AppModerationStore.noticeVersion` is
/// bumped. A copy edit does not bump it.
///
/// Not per robot, and not in the iCloud mirror: an agreement is the reader's, on
/// the device they gave it on.
public struct PersonaGenerationConsent {
    public static let version = 1

    static let key = "ReachyKit.personaGenerationConsentVersion"

    private let defaults: UserDefaults

    /// Injectable for the reason `PinnedAppStore` is: `swift test --parallel` runs
    /// suites concurrently against one `UserDefaults` table.
    public init(defaults: UserDefaults = KnownRobots.defaults) {
        self.defaults = defaults
    }

    /// Whether the agreement on record is to the notice as it reads today. A reader
    /// who never agreed reads as version 0, which is older than any notice.
    public var isGiven: Bool {
        defaults.integer(forKey: Self.key) >= Self.version
    }

    public func give() {
        defaults.set(Self.version, forKey: Self.key)
    }
}
