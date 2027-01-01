import ReachyDesign
import ReachyKit
import SwiftUI

/// The motors that the robot itself reports as faulty.
///
/// Only a daemon with pollen-robotics/reachy_mini#1756 reports them, and none was released
/// on 2027-01-01. Everywhere else this section does not appear.
struct MotorFaultRows: View {
    let faults: MotorFaults
    /// Opens the check. `nil` where the check is already on screen.
    var check: (() -> Void)?

    var body: some View {
        Section {
            ForEach(faults.motorNames, id: \.self) { name in
                Label {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(verbatim: Self.title(name))
                            .foregroundStyle(Tone.warning.style)
                        // The daemon's own words, which no catalogue can hold (project rule 9).
                        if let errors = faults.hardwareErrors[name] {
                            Text(verbatim: errors.joined(separator: ", "))
                                .font(Typography.detail)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Tone.warning.style)
                }
            }
            if let check {
                Button(.reachy("Check the robot"), systemImage: "checklist", action: check)
            }
        } header: {
            Text(.reachy("Motor faults"))
        } footer: {
            Text(advice)
        }
    }

    /// A motor that is off without an error can come back with the power. One with an error
    /// stopped for a reason, and starting it again under the same load repeats it.
    private var advice: LocalizedStringResource {
        faults.hardwareErrors.isEmpty
            ? .reachy("These motors are off while the robot is awake. Put the robot to sleep and wake it up again.")
            : .reachy("Look for something that blocks or loads the motor before you wake the robot up again.")
    }

    private static func title(_ name: String) -> String {
        RobotMotor(daemonName: name).map(RobotMotorCaption.name) ?? name
    }
}
