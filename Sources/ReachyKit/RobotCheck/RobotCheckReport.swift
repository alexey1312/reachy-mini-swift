import Foundation
import ReachyJSON

/// What a robot check found, as text that the owner can read, share and send.
///
/// A log and not copy: English names and UTC times, as the connection journal has, so a
/// report reads the same from each device in each language. First a summary for a person,
/// and then the same facts as JSON for a tool.
///
/// **It says what was not measured.** A step without evidence is "not-checked" with a
/// reason, and a robot whose software does not report motor faults gets a sentence that
/// says so.
///
/// **It names nobody.** Each free text goes through `IncidentScrubber` (addresses, `.local`
/// hosts, tokens) and then loses each value of ``Facts/privateValues``: the robot's name,
/// its serial number, the host and the Hugging Face name. `RobotCheckReportTests` holds it.
public struct RobotCheckReport: Sendable, Equatable {
    /// What the plan does not know: the app, the robot and its last readings.
    public struct Facts: Sendable, Equatable {
        public var app: String?
        public var platform: String
        public var daemonVersion: String?
        public var robot: DaemonFlavour?
        public var link: String
        /// The answer of the daemon about its motors. `nil` when it does not say.
        public var motorFaults: MotorFaults?
        public var motorMode: String?
        public var fault: String?
        public var controlLoop: ControlLoopStats?
        public var incidents: [ConnectionIncident]
        /// Values that must not be in the report, wherever a text carries one.
        public var privateValues: [String]

        public init(
            app: String? = nil,
            platform: String,
            daemonVersion: String? = nil,
            robot: DaemonFlavour? = nil,
            link: String,
            motorFaults: MotorFaults? = nil,
            motorMode: String? = nil,
            fault: String? = nil,
            controlLoop: ControlLoopStats? = nil,
            incidents: [ConnectionIncident] = [],
            privateValues: [String] = []
        ) {
            self.app = app
            self.platform = platform
            self.daemonVersion = daemonVersion
            self.robot = robot
            self.link = link
            self.motorFaults = motorFaults
            self.motorMode = motorMode
            self.fault = fault
            self.controlLoop = controlLoop
            self.incidents = incidents
            self.privateValues = privateValues
        }
    }

    /// The journal holds more, and a report about one check needs the recent part.
    public static let incidentLimit = 20

    public let text: String
    public let date: Date

    public init(plan: RobotCheckPlan, facts: Facts, date: Date) {
        self.date = date
        let content = Content(plan: plan, facts: facts, date: date)
        text = content.markdown
    }

    public var filename: String {
        let stamp = Date.ISO8601FormatStyle().year().month().day().time(includingFractionalSeconds: false)
            .timeSeparator(.omitted)
        return "reachy-check-\(date.formatted(stamp)).md"
    }
}

/// The facts after the scrub, in the shape that the JSON has.
private struct Content: Encodable {
    struct Step: Encodable {
        var step: String
        var result: String
        var reason: String
    }

    struct Motor: Encodable {
        var motor: String
        var result: String
        /// Radians. Absent when the motor was not measured.
        var largestError: Double?
    }

    struct Loop: Encodable {
        var frequencyHz: Double?
        var maxIntervalSeconds: Double?
        var errorCount: Int?
        var motorController: String?
    }

    struct Incident: Encodable {
        var date: String
        var kind: String
        var detail: String?
    }

    var format = "reachy-robot-check/1"
    var date: String
    var app: String
    var platform: String
    var daemon: String
    var robot: String
    var link: String
    var steps: [Step]
    var motors: [Motor]
    var tolerance = MotorProbe.tolerance
    var toleranceIsCalibrated = false
    var ownerSawMovement: Bool?
    var reportsMotorFaults: Bool
    var motorsOff: [String]
    var hardwareErrors: [String: [String]]
    var motorMode: String?
    var fault: String?
    var controlLoop: Loop?
    var restoration: String
    var incidents: [Incident]

    init(plan: RobotCheckPlan, facts: RobotCheckReport.Facts, date: Date) {
        let clean = Redaction(privateValues: facts.privateValues)
        self.date = date.formatted(.iso8601)
        app = facts.app ?? Self.missing
        platform = facts.platform
        daemon = facts.daemonVersion.map(clean.callAsFunction) ?? Self.missing
        robot = facts.robot.map { "\($0)" } ?? Self.missing
        link = facts.link
        steps = RobotCheckPlan.Part.allCases.map { part in
            let result = plan.result(part)
            return Step(step: part.rawValue, result: result.verdict.rawValue, reason: result.reason.rawValue)
        }
        motors = plan.evidence.map {
            Motor(
                motor: $0.motor.daemonName,
                result: $0.verdict.rawValue,
                largestError: $0.largestError.map { ($0 * 1000).rounded() / 1000 }
            )
        }
        ownerSawMovement = plan.sawMovement
        reportsMotorFaults = facts.motorFaults != nil || plan.faults != nil
        let faults = (plan.faults ?? MotorFaults()).merging(facts.motorFaults ?? MotorFaults())
        motorsOff = faults.motorsOff.map(clean.callAsFunction)
        hardwareErrors = Dictionary(
            faults.hardwareErrors.map { (clean($0.key), $0.value.map(clean.callAsFunction)) },
            uniquingKeysWith: +
        )
        motorMode = facts.motorMode
        fault = facts.fault.map(clean.callAsFunction)
        controlLoop = facts.controlLoop.map {
            Loop(
                frequencyHz: $0.frequencyHz,
                maxIntervalSeconds: $0.maxIntervalSeconds,
                errorCount: $0.errorCount,
                motorController: $0.motorController.map(clean.callAsFunction)
            )
        }
        restoration = switch plan.restoration {
        case .notNeeded: "not-needed"
        case .restored: "restored"
        case let .notRestored(reason): "not-restored (\(reason.rawValue))"
        }
        incidents = facts.incidents.suffix(RobotCheckReport.incidentLimit).map {
            Incident(
                date: $0.date.formatted(.iso8601),
                kind: $0.kind.rawValue,
                detail: $0.detail.map(clean.callAsFunction)
            )
        }
    }

    /// A log token, as in the connection journal.
    static let missing = "unknown"
}

private extension Content {
    var markdown: String {
        ([head, results, motorLines, health, events, details].compactMap(\.self)).joined(separator: "\n\n") + "\n"
    }

    var head: String {
        """
        # Robot check

        - Date: \(date)
        - App: \(app), \(platform)
        - Robot: \(robot), software \(daemon)
        - Connection: \(link)
        """
    }

    var results: String {
        let lines = steps.map { "- \($0.step): \($0.result) (\($0.reason))" }
        return (["## Results", ""] + lines + ["- robot after the check: \(restoration)"]).joined(separator: "\n")
    }

    var motorLines: String {
        var lines = ["## Motors", ""]
        if reportsMotorFaults {
            lines.append(
                motorsOff.isEmpty && hardwareErrors.isEmpty
                    ? "- The robot reports no motor fault."
                    : "- Motors off: \(motorsOff.isEmpty ? "none" : motorsOff.joined(separator: ", "))"
            )
            for (motor, errors) in hardwareErrors.sorted(by: { $0.key < $1.key }) {
                lines.append("- \(motor) reports: \(errors.joined(separator: ", "))")
            }
        } else if link == "relay" {
            lines.append("- Motor faults are not reported over this connection.")
        } else {
            lines.append("- This robot software does not report motor faults.")
        }
        lines += motors.map { motor in
            guard let error = motor.largestError else { return "- \(motor.motor): \(motor.result)" }
            return "- \(motor.motor): \(motor.result), largest miss \(error) rad"
        }
        lines.append("")
        lines.append("The limit of \(tolerance) rad is not calibrated on a real robot.")
        lines.append("A pass means that the motor reached two poses. It does not prove that the motor is healthy.")
        return lines.joined(separator: "\n")
    }

    var health: String? {
        var lines: [String] = []
        if let fault { lines.append("- Fault: \(fault)") }
        if let motorMode { lines.append("- Motor mode: \(motorMode)") }
        if let rate = controlLoop?.frequencyHz { lines.append("- Control loop: \(rate) Hz") }
        if let gap = controlLoop?.maxIntervalSeconds { lines.append("- Longest gap: \(gap) s") }
        if let errors = controlLoop?.errorCount { lines.append("- Errors in the last second: \(errors)") }
        if let controller = controlLoop?.motorController { lines.append("- Motor controller: \(controller)") }
        return lines.isEmpty ? nil : (["## Health", ""] + lines).joined(separator: "\n")
    }

    var events: String? {
        guard !incidents.isEmpty else { return nil }
        let lines = incidents.map { "- \($0.date) \($0.kind)\($0.detail.map { ": \($0)" } ?? "")" }
        return (["## Recent connection events", ""] + lines).joined(separator: "\n")
    }

    var details: String? {
        // Encoded and then written again with sorted keys: the codec promises no order, and
        // two reports of one check must be the same text.
        guard let encoded = try? JSONCodec.web.encode(self),
              let object = try? JSONSerialization.jsonObject(with: encoded),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8)
        else { return nil }
        return "## Details\n\n```json\n\(json)\n```"
    }
}

/// The scrub of the journal, and then the values that only this session knows.
private struct Redaction {
    let privateValues: [String]

    /// The longest first, so a name inside a longer one does not leave the rest behind.
    init(privateValues: [String]) {
        self.privateValues = privateValues
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
    }

    /// The private values go first: the scrub changes an address inside one, and the value
    /// would then no longer match.
    func callAsFunction(_ text: String) -> String {
        let named = privateValues.reduce(text) { text, value in
            text.replacingOccurrences(
                of: #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: value) + #"(?![\p{L}\p{N}])"#,
                with: "<removed>",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        return IncidentScrubber.scrub(named)
    }
}
