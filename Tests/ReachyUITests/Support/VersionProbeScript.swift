import Foundation
import ReachyKit
@testable import ReachyUI

/// Answers the HTTP handshake from a script, per host, so that no test needs a server. A nil
/// answer is a daemon that did not answer. The last answer for a host stays.
final class VersionProbeScript: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: [RobotVersionReading?]]
    private var asked: [String] = []

    init(_ answers: [String: [RobotVersionReading?]] = [:]) {
        self.answers = answers
    }

    var askedHosts: [String] {
        lock.withLock { asked }
    }

    var probe: OnboardingUpdateModel.Probe {
        { [self] address in answer(address) }
    }

    private func answer(_ address: RobotAddress) -> RobotVersionReading? {
        lock.withLock {
            asked.append(address.host)
            guard var queue = answers[address.host], let first = queue.first else { return nil }
            if queue.count > 1 {
                queue.removeFirst()
                answers[address.host] = queue
            }
            return first
        }
    }
}
