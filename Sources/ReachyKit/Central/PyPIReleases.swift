import Foundation
import ReachyJSON

/// The newest stable release of the robot's software, read off PyPI by this device.
///
/// Over the LAN the robot answers `/update/available` itself. Over the relay nothing
/// answers it: the data channel carries `start_update` and no verb that asks whether
/// there is an update. So this device asks the index the robot asks,
/// `https://pypi.org/pypi/reachy-mini/json`, and compares the answer with the version
/// that the robot reports.
///
/// **The robot keeps the last word.** `start_update` checks PyPI again on the robot and
/// refuses with "No update available" when it finds nothing newer. This check only
/// decides whether the button is offered.
///
/// **Stable releases only.** The daemon reads `info.version` for its stable check
/// (`utils/wireless_version/update_available.py`), and so does this. A release that is
/// a pre-release, or whose files are all yanked or absent, is not a candidate.
public struct PyPIReleases: Sendable {
    public static let projectURL: URL = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "pypi.org"
        components.path = "/pypi/reachy-mini/json"
        // A literal host and path; nothing here can fail to form.
        // swiftlint:disable:next force_unwrapping
        return components.url!
    }()

    /// What went wrong with the index. English like every `ReachyKitError`.
    public enum Failure: Error, Equatable, LocalizedError {
        case http(Int)
        /// The index lists no stable release at all.
        case noStableRelease

        public var errorDescription: String? {
            switch self {
            case let .http(statusCode): "PyPI answered HTTP \(statusCode)"
            case .noStableRelease: "PyPI lists no stable release of the robot's software"
            }
        }
    }

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// The newest stable version on PyPI, for example `1.15.1`.
    public func latestStable() async throws -> String {
        let (data, response) = try await session.data(from: Self.projectURL)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200 ..< 300).contains(statusCode) else { throw Failure.http(statusCode) }
        let index = try JSONCodec.web.decode(Index.self, from: data)
        guard let latest = Self.latestStable(in: index) else { throw Failure.noStableRelease }
        return latest
    }

    /// Whether `candidate` is newer than `installed`, as the daemon ranks them.
    ///
    /// A pre-release ranks below the release it precedes, so `1.15.0rc1` is older than
    /// `1.15.0`, and the numbers compare as numbers, so `1.10.0` is newer than `1.9.3`.
    /// A version that does not read as one is offered rather than hidden: the robot's
    /// own check decides, and it refuses what it does not need.
    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        guard let candidate = ReleaseVersion(candidate), let installed = ReleaseVersion(installed) else {
            return true
        }
        return candidate > installed
    }

    static func latestStable(in index: Index) -> String? {
        let listed = index.releases.compactMap { version, files -> ReleaseVersion? in
            guard !files.isEmpty, files.contains(where: { $0.yanked != true }) else { return nil }
            return ReleaseVersion(version)
        }
        let candidates = listed + [index.info.version].compactMap(ReleaseVersion.init)
        return candidates.filter { !$0.isPreRelease }.max()?.text
    }

    /// `{info: {version}, releases: {version: [{yanked}]}}`, and nothing else of the
    /// ~1 MB the index sends.
    struct Index: Decodable {
        struct Info: Decodable {
            let version: String
        }

        struct File: Decodable {
            let yanked: Bool?
        }

        let info: Info
        let releases: [String: [File]]
    }
}

/// One PyPI version, ranked as the daemon ranks it.
///
/// `X.Y.Z`, then an optional pre-release or development suffix in any of PEP 440's
/// spellings: `1.10.0rc5`, `1.10.0.dev0`, `1.10.0-rc.1`. A suffix ranks the version
/// below the release with the same numbers. Two suffixes on the same numbers rank
/// equal, which no question here needs to tell apart.
struct ReleaseVersion: Comparable {
    let text: String
    let numbers: [Int]
    let isPreRelease: Bool

    init?(_ text: String) {
        let trimmed = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        var numbers: [Int] = []
        var suffix = ""
        for (index, part) in parts.enumerated() {
            guard index < 3 else {
                suffix += "." + part
                continue
            }
            let digits = part.prefix(while: \.isNumber)
            guard let number = Int(digits) else { return nil }
            numbers.append(number)
            suffix += part.dropFirst(digits.count)
        }
        self.text = text
        self.numbers = numbers
        isPreRelease = !suffix.isEmpty
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.numbers != rhs.numbers {
            return lhs.numbers.lexicographicallyPrecedes(rhs.numbers)
        }
        return lhs.isPreRelease && !rhs.isPreRelease
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.numbers == rhs.numbers && lhs.isPreRelease == rhs.isPreRelease
    }
}
