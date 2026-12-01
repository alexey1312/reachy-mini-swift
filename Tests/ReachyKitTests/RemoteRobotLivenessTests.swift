import Foundation
@testable import ReachyKit
import Testing

/// The one question the camera asks when the app comes back over the relay: does the
/// robot still answer on the data channel?
@Suite("Relay liveness", .timeLimit(.minutes(1)))
struct RemoteRobotLivenessTests {
    @Test("a robot that answers is alive")
    func answerIsAlive() async {
        let channel = FakeDataChannel(replies: ["get_version": #"{"version":"1.15.1"}"#])
        let connection = RemoteRobotConnection(channel: channel, timeout: .seconds(5))

        #expect(await connection.answersOverDataChannel() == true)
        #expect(channel.sent.count == 1)
    }

    /// Asked past the identity the session cached on connect: a cached answer would say
    /// that the robot was there once, and nothing about the link now.
    @Test("each ask goes to the robot, even with the identity known")
    func asksPastTheCache() async throws {
        let channel = FakeDataChannel(replies: [
            "get_version": #"{"version":"1.15.1"}"#,
            "get_hardware_id": #"{"hardware_id":"hw-relay"}"#,
        ])
        let connection = RemoteRobotConnection(channel: channel, timeout: .seconds(5))
        _ = try await connection.identity()
        let before = channel.sent.count

        #expect(await connection.answersOverDataChannel() == true)
        #expect(channel.sent.count == before + 1)
    }

    @Test("a robot that stays silent for the reply budget is not")
    func silenceIsNotAlive() async {
        let channel = FakeDataChannel()
        let connection = RemoteRobotConnection(channel: channel, timeout: .milliseconds(200))

        #expect(await connection.answersOverDataChannel() == false)
    }
}
