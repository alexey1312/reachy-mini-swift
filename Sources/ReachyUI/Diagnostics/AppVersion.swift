import Foundation

/// This app's version and build, as the main bundle states them.
///
/// A value rather than a read inside the screen, so that a capture can hand in a
/// fixed one: a reference that drew the real version would move at every release.
struct AppVersion: Equatable, Sendable {
    let version: String?
    let build: String?

    static var current: AppVersion {
        AppVersion(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    /// `0.7.7 (318)`, or as much of it as the bundle states. `nil` from a process
    /// with no version at all, which is what `swift test` is.
    var text: String? {
        switch (version, build) {
        case let (version?, build?): "\(version) (\(build))"
        case let (version?, nil): version
        case let (nil, build?): "(\(build))"
        case (nil, nil): nil
        }
    }
}
