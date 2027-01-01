import Foundation
@testable import ReachyKit
import Testing

@Suite("Robot check report")
struct RobotCheckReportTests {
    private static let date = Date(timeIntervalSince1970: 1_798_800_000)

    private static func incident(_ detail: String, at index: Int = 0) -> ConnectionIncident {
        ConnectionIncident(
            id: index, kind: .linkDegraded, date: date.addingTimeInterval(Double(index)), detail: detail
        )
    }

    private static func measuredPlan() -> RobotCheckPlan {
        var plan = RobotCheckPlan()
        _ = plan.handle(.begin)
        _ = plan.handle(.runMotors(isAwake: true))
        for angles in MotorProbe.expected {
            _ = plan.handle(.motionEnded(ticket: plan.ticket, .done(reading: MotorProbe.Reading(angles: angles))))
        }
        _ = plan.handle(.motionEnded(ticket: plan.ticket, .done(reading: nil)))
        _ = plan.handle(.sawMovement(true))
        _ = plan.handle(.next)
        _ = plan.handle(.answer(.init(.problem, .ownerSawNoPicture)))
        _ = plan.handle(.next)
        _ = plan.handle(.next)
        return plan
    }

    /// Each free text of the report, with each private value in it.
    @Test("no name, address, serial number, account or token leaves in any field")
    func scrub() {
        let secrets = [
            "Робби", "Kitchen Robot", "a1b2c3d4e5f60718", "192.168.1.42", "robbie.local", "ada-l", "HomeNet 5G",
            "hf_AbCdEfGh12345678", "fe80::1c2d:3e4f",
        ]
        let text = "of " + secrets.joined(separator: ", ") + " end"
        let facts = RobotCheckReport.Facts(
            app: "0.9.0 (1)", platform: "iOS 27.0", daemonVersion: "1.16.0+\(secrets[4])", robot: .wireless,
            link: "lan",
            motorFaults: MotorFaults(motorsOff: [text], hardwareErrors: [text: [text]]),
            fault: text,
            controlLoop: ControlLoopStats(motorController: text),
            incidents: [Self.incident(text)],
            privateValues: ["Робби", "Kitchen Robot", "a1b2c3d4e5f60718", "ada-l", "HomeNet 5G", " "]
        )
        let report = RobotCheckReport(plan: Self.measuredPlan(), facts: facts, date: Self.date).text
        for secret in secrets {
            #expect(!report.localizedCaseInsensitiveContains(secret), "\(secret)")
        }
        #expect(report.contains("<removed>"))
        #expect(report.contains(" end"))
    }

    @Test("a private value inside a longer word stays, so a short name does not break the text")
    func wholeWords() {
        let facts = RobotCheckReport.Facts(
            platform: "iOS", link: "lan", fault: "motor or Mo failed", privateValues: ["Mo"]
        )
        let report = RobotCheckReport(plan: RobotCheckPlan(), facts: facts, date: Self.date).text
        #expect(report.contains("motor or <removed> failed"))
    }

    @Test("a robot that does not report motor faults says so")
    func silentDaemon() {
        func text(_ faults: MotorFaults?, link: String = "lan") -> String {
            let facts = RobotCheckReport.Facts(platform: "iOS", link: link, motorFaults: faults)
            return RobotCheckReport(plan: Self.measuredPlan(), facts: facts, date: Self.date).text
        }
        #expect(text(nil).contains("This robot software does not report motor faults."))
        #expect(text(nil, link: "relay").contains("Motor faults are not reported over this connection."))
        #expect(text(MotorFaults()).contains("The robot reports no motor fault."))
        #expect(text(MotorFaults(motorsOff: ["stewart_1"])).contains("Motors off: stewart_1"))
    }

    @Test("each step has a result and a reason, in the text and in the JSON")
    func results() throws {
        let facts = RobotCheckReport.Facts(
            app: "0.9.0", platform: "iOS 27.0", daemonVersion: "1.16.0", robot: .lite, link: "lan"
        )
        let report = RobotCheckReport(plan: Self.measuredPlan(), facts: facts, date: Self.date)
        for line in [
            "- motors: pass (moved-as-commanded)", "- camera: problem (owner-saw-no-picture)",
            "- microphone: not-checked (skipped)", "- sound: not-checked (skipped)",
            "- robot after the check: restored", "not calibrated on a real robot",
        ] {
            #expect(report.text.contains(line), "\(line)")
        }
        let start = try #require(report.text.range(of: "```json\n"))
        let end = try #require(report.text.range(of: "\n```", range: start.upperBound ..< report.text.endIndex))
        let json = try #require(JSONSerialization.jsonObject(
            with: Data(report.text[start.upperBound ..< end.lowerBound].utf8)
        ) as? [String: Any])
        #expect((json["steps"] as? [[String: Any]])?.count == 4)
        #expect((json["motors"] as? [[String: Any]])?.count == 9)
        #expect(json["toleranceIsCalibrated"] as? Bool == false)
        #expect(report.filename == "reachy-check-2027-01-01T104000.md")
    }

    @Test("an unmeasured motor is never a pass in the report")
    func unmeasured() {
        let facts = RobotCheckReport.Facts(platform: "iOS", link: "lan")
        let report = RobotCheckReport(plan: RobotCheckPlan(), facts: facts, date: Self.date).text
        #expect(!report.contains(": pass"))
        #expect(report.contains("- stewart_1: not-checked\n"))
    }

    @Test("only the recent connection events are in it")
    func recentIncidents() {
        let facts = RobotCheckReport.Facts(
            platform: "iOS", link: "lan", incidents: (0 ..< 30).map { Self.incident("event-\($0).", at: $0) }
        )
        let report = RobotCheckReport(plan: RobotCheckPlan(), facts: facts, date: Self.date).text
        #expect(!report.contains("event-9."))
        #expect(report.contains("event-10."))
    }
}
