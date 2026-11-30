import Foundation
@testable import ReachyKit
import ReachyTestSupport
import Testing

/// The newest stable release, as this device reads it off PyPI for a robot over the relay.
/// The shapes are PyPI's own JSON API, cut to `info.version` and each release's `yanked`.
@Suite("PyPI releases", .timeLimit(.minutes(1)))
struct PyPIReleasesTests {
    private static func index(info: String, releases: [String: [Bool]]) -> String {
        let listed = releases.map { version, files in
            let entries = files.map { #"{"yanked": \#($0), "filename": "f.whl"}"# }.joined(separator: ",")
            return #""\#(version)": [\#(entries)]"#
        }
        let info = #"{"version": "\#(info)", "name": "reachy-mini"}"#
        return #"{"info": \#(info), "releases": {\#(listed.joined(separator: ","))}}"#
    }

    private func releases(_ json: String, status: Int = 200) -> (PyPIReleases, URLSession) {
        let session = StubURLProtocol.makeSession(["/pypi/reachy-mini/json": .init(statusCode: status, json: json)])
        return (PyPIReleases(session: session), session)
    }

    @Test("the project's JSON on pypi.org is what is asked")
    func asksPyPI() async throws {
        let (releases, session) = releases(Self.index(info: "1.15.1", releases: ["1.15.1": [false]]))

        _ = try await releases.latestStable()

        let url = try #require(StubURLProtocol.requests(for: session).first?.url)
        #expect(url.scheme == "https")
        #expect(url.host == "pypi.org")
        #expect(url.path == "/pypi/reachy-mini/json")
    }

    /// PyPI lists `1.16.0rc1` and `1.15.0rc1` beside `1.15.1`, and orders the keys as
    /// strings. A stable check takes neither candidate.
    @Test("pre-releases are ignored")
    func ignoresPreReleases() async throws {
        let (releases, _) = releases(Self.index(
            info: "1.15.1",
            releases: [
                "1.9.0": [false],
                "1.15.0rc1": [false],
                "1.15.1": [false],
                "1.16.0rc1": [false],
                "1.16.0.dev0": [false],
            ]
        ))

        #expect(try await releases.latestStable() == "1.15.1")
    }

    /// `1.10.0` sorts before `1.9.3` as a string, and after it as a version.
    @Test("versions compare as numbers")
    func comparesAsNumbers() async throws {
        let (releases, _) = releases(Self.index(info: "1.9.3", releases: ["1.9.3": [false], "1.10.0": [false]]))

        #expect(try await releases.latestStable() == "1.10.0")
    }

    /// pip refuses a release whose every file is yanked, and the robot would refuse it too.
    @Test("a yanked or empty release is not offered")
    func skipsYankedReleases() async throws {
        let (releases, _) = releases(Self.index(
            info: "1.15.0",
            releases: ["1.15.0": [false], "1.15.1": [true, true], "1.15.2": []]
        ))

        #expect(try await releases.latestStable() == "1.15.0")
    }

    @Test("a refusal from PyPI is an error, not an answer")
    func failsOnHTTPError() async {
        let (releases, _) = releases("{}", status: 503)

        await #expect(throws: PyPIReleases.Failure.http(503)) {
            _ = try await releases.latestStable()
        }
    }

    @Test("an index with no stable release is an error")
    func failsWithNoStableRelease() async {
        let (releases, _) = releases(Self.index(info: "1.0.0rc1", releases: ["1.0.0rc1": [false]]))

        await #expect(throws: PyPIReleases.Failure.noStableRelease) {
            _ = try await releases.latestStable()
        }
    }

    /// The daemon's ranking (`_semver_version`): a pre-release before its release, numbers
    /// as numbers, and a development build of the next release ahead of this one.
    @Test(
        "newer is decided as the daemon decides it",
        arguments: [
            ("1.15.1", "1.15.0", true),
            ("1.15.1", "1.15.1", false),
            ("1.15.0", "1.15.0rc1", true),
            ("1.10.0", "1.9.3", true),
            ("1.9.3", "1.10.0", false),
            ("1.15.1", "1.16.0.dev0", false),
            ("1.15.1", "v1.15.1", false),
        ]
    )
    func ranksVersions(candidate: String, installed: String, isNewer: Bool) {
        #expect(PyPIReleases.isNewer(candidate, than: installed) == isNewer)
    }

    /// The robot's own check decides what this one cannot read.
    @Test("a version that does not read is offered, not hidden")
    func offersWhatItCannotRead() {
        #expect(PyPIReleases.isNewer("1.15.1", than: "unknown"))
    }
}
