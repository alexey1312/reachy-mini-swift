import Foundation
import ReachyJSON
@testable import ReachyKit
import Testing

/// Both shapes of the status: daemon 1.16.0, which says nothing about a motor that
/// switched itself off, and pollen-robotics/reachy_mini#1756, which no release has yet.
/// The second fixture is written from the source of that change, not recorded.
@Suite("Motor faults in the daemon status")
struct MotorFaultsTests {
    private static func status(_ extra: String) throws -> Components.Schemas.DaemonStatus {
        let json = """
        {"robot_name":"reachy_mini","state":"running","wireless_version":true,
         "desktop_app_daemon":false,"simulation_enabled":false,"mockup_sim_enabled":false,
         "no_media":false,"media_released":false,"camera_specs_name":"wireless","version":"1.16.0",
         "backend_status":{"ready":true,"motor_control_mode":"enabled","last_alive":1.0,
           "control_loop_stats":{}\(extra)}}
        """
        return try JSONCodec.daemon.decode(Components.Schemas.DaemonStatus.self, from: Data(json.utf8))
    }

    @Test("a daemon without the fields does not say, and that is not a clean answer")
    func releasedDaemon() throws {
        let status = try Self.status("")
        #expect(status.backendStatus?.value1?.motorControlMode == .enabled)
        #expect(status.motorFaults == nil)
    }

    @Test("a daemon with the fields and no fault says so")
    func noFault() throws {
        let faults = try #require(Self.status(#","hardware_errors":{},"motors_off":[]"#).motorFaults)
        #expect(faults.isEmpty)
    }

    @Test("a motor that is off is read while the mode still says enabled")
    func motorOff() throws {
        let status = try Self.status(
            #","hardware_errors":{"stewart_3":["Overload Error"]},"motors_off":["left_antenna","stewart_3"]"#
        )
        #expect(status.backendStatus?.value1?.motorControlMode == .enabled)
        let faults = try #require(status.motorFaults)
        #expect(faults.motorsOff == ["left_antenna", "stewart_3"])
        #expect(faults.hardwareErrors == ["stewart_3": ["Overload Error"]])
        #expect(faults.motorNames == ["stewart_3", "left_antenna"])
    }

    @Test("one field alone is enough")
    func oneField() throws {
        #expect(try Self.status(#","motors_off":["stewart_1"]"#).motorFaults?.motorsOff == ["stewart_1"])
    }

    @Test("another shape reads as absent and does not break the status", arguments: [
        #","motors_off":"stewart_1","hardware_errors":null"#,
        #","motors_off":{"stewart_1":true},"hardware_errors":["a"]"#,
        #","motors_off":null"#,
        #","motors_off":7,"hardware_errors":false"#,
    ])
    func otherShape(extra: String) throws {
        let status = try Self.status(extra)
        #expect(status.backendStatus?.value1?.motorControlMode == .enabled)
        #expect(status.motorFaults == nil)
    }

    @Test("values of another type inside a field are left out")
    func mixedValues() throws {
        let faults = try #require(
            Self.status(#","motors_off":["stewart_1",3,null],"hardware_errors":{"stewart_2":"x","stewart_4":["y",1]}"#)
                .motorFaults
        )
        #expect(faults.motorsOff == ["stewart_1"])
        #expect(faults.hardwareErrors == ["stewart_4": ["y"]])
    }

    @Test("each motor has the daemon's name, and an unknown name stays")
    func names() {
        for motor in RobotMotor.allCases {
            #expect(RobotMotor(daemonName: motor.daemonName) == motor)
        }
        #expect(MotorFaults(motorsOff: ["tail", "right_antenna"]).motorNames == ["right_antenna", "tail"])
    }

    @Test("two readings together keep each fault once")
    func merging() {
        let first = MotorFaults(motorsOff: ["stewart_1"], hardwareErrors: ["stewart_1": ["a"]])
        let second = MotorFaults(motorsOff: ["stewart_1", "stewart_2"], hardwareErrors: ["stewart_1": ["a", "b"]])
        #expect(first.merging(second) == MotorFaults(
            motorsOff: ["stewart_1", "stewart_2"], hardwareErrors: ["stewart_1": ["a", "b"]]
        ))
    }
}
