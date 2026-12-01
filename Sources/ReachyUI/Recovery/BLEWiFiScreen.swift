import ReachyDesign
import ReachyKit
import SwiftUI

/// What the robot says about its Wi-Fi, read over Bluetooth, and the way to move it.
///
/// It is in the unlocked commands sheet because only the PIN session brings the saved
/// networks. The robot it is for is one the LAN cannot reach, so nothing here asks the
/// LAN anything.
struct BLEWiFiStatusSection: View {
    let model: BLEWiFiModel
    let changeNetwork: () -> Void

    var body: some View {
        Section {
            LabeledContent(.reachy("Mode")) {
                if model.isReading, model.status == nil {
                    ProgressView()
                } else {
                    Text(WiFiModeCaption.text(for: model.status))
                }
            }
            if let current = model.currentNetwork {
                LabeledContent(.reachy("Network"), value: current)
            }
            if let address = model.address {
                LabeledContent(.reachy("Address"), value: address)
            }
            // The robot's own reason for its last failed join, in its own words. Not under a
            // robot that is on a network: the robot keeps the reason until its next join.
            if model.currentNetwork == nil, let error = model.status?.error, model.status?.mode != nil {
                Text(error)
                    .font(Typography.detail)
                    .foregroundStyle(Tone.warning.style)
            }
            // Open during a join too: the screen it opens is where the join is shown.
            Button(.reachy("Change network"), action: changeNetwork)
                .disabled(model.isReading)
        } header: {
            Text(.reachy("Network"))
        } footer: {
            Text(.reachy("Read over Bluetooth, so this works while the robot is off your network."))
        }
        Section {
            switch model.savedNetworks {
            case let .some(saved) where saved.isEmpty:
                Text(.reachy("The robot has no saved networks."))
                    .foregroundStyle(.secondary)
            case let .some(saved):
                ForEach(saved, id: \.self) { network in
                    Text(network)
                }
            case .none:
                Text(model.readFailure ?? "—")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(.reachy("Saved networks"))
        } footer: {
            Text(
                .reachy(
                    // swiftlint:disable:next line_length
                    "The robot joins a saved network again with the password it keeps. A network it fails to join is removed from this list."
                )
            )
        }
    }
}

/// Moves a robot that is already set up to another network, over Bluetooth.
///
/// Pushed inside the commands sheet. The model is the console's own (`BLEConsoleModel.wifi`),
/// so leaving this screen while the robot joins loses nothing: the join runs on, and coming
/// back shows how it ended.
struct BLEWiFiScreen: View {
    let console: BLEConsoleModel

    @Environment(\.dismiss) private var dismiss

    private var model: BLEWiFiModel {
        console.wifi
    }

    private var isLocked: Bool {
        console.stage != .unlocked
    }

    var body: some View {
        Form {
            if isLocked {
                unlock
            }
            switch model.phase {
            case .editing:
                editor
            case let .joining(ssid):
                joining(ssid)
            case let .joined(ssid, address):
                joined(ssid, address: address)
            case let .failed(ssid, reason):
                failed(ssid, reason: reason)
            case let .refused(reason):
                refused(reason)
            case let .unconfirmed(ssid):
                unconfirmed(ssid)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(.reachy("Change network"))
    }

    /// The robot ended the session. The code opens a new one, and nothing the reader chose
    /// is lost in between.
    private var unlock: some View {
        Section {
            BLEPINRows(model: console)
        } header: {
            Text(.reachy("Code"))
        } footer: {
            Text(
                .reachy(
                    // swiftlint:disable:next line_length
                    "The robot ended its session. Enter the code again, then send the network again. What you chose stays here."
                )
            )
        }
    }

    @ViewBuilder
    private var editor: some View {
        Section {
            NetworkCredentialsFields(
                networks: model.choices,
                selected: Binding(get: { model.selected }, set: { model.selected = $0 }),
                manualSSID: Binding(get: { model.manualSSID }, set: { model.manualSSID = $0 }),
                password: Binding(get: { model.password }, set: { model.password = $0 }),
                isScanning: model.isScanning,
                scanFailure: model.scanFailure,
                hasScanned: model.hasScanned
            ) {
                Task { await model.scan() }
            }
        } header: {
            Text(.reachy("Network"))
        } footer: {
            VStack(alignment: .leading, spacing: Space.sm) {
                if model.chosenNetworkIsSaved {
                    Label(
                        .reachy("The robot has this network saved, so the password can stay empty."),
                        systemImage: "checkmark.circle"
                    )
                }
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The robot fits only a handful of names into one Bluetooth message and cannot say how many it left out, so a network missing from the list is normal — type it in under \"Other network…\"."
                    )
                )
            }
        }
        .disabled(isLocked)

        Section {
            ReachyActionButton(.reachy("Send to the robot"), fullWidth: true) {
                Task { await model.join() }
            }
            .disabled(isLocked || !model.canJoin)
        } footer: {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The robot leaves the network it is on now. If it cannot join the new one, it removes it and goes back to its own hotspot, and this screen offers the way back."
                    )
                )
                Label(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The password is encrypted for this robot before it is sent, but someone within Bluetooth range could still interfere with the exchange. Set the robot up somewhere you trust."
                    ),
                    systemImage: "lock.trianglebadge.exclamationmark"
                )
                .foregroundStyle(Tone.warning.style)
            }
        }
    }

    private func joining(_ ssid: String) -> some View {
        Section {
            HStack(spacing: Space.sm) {
                ProgressView()
                Text(.reachy("This takes up to a minute."))
                    .foregroundStyle(.secondary)
            }
            LabeledContent(.reachy("Network"), value: ssid)
        } header: {
            Text(.reachy("Joining the network"))
        } footer: {
            Text(
                .reachy("The Bluetooth link stays up while the robot changes networks. The journal shows what it does.")
            )
        }
    }

    private func joined(_ ssid: String, address: String?) -> some View {
        Section {
            Label(.reachy("The robot is on the network"), systemImage: "checkmark.circle")
                .foregroundStyle(Tone.success.style)
            LabeledContent(.reachy("Network"), value: ssid)
            if let address {
                LabeledContent(.reachy("Address"), value: address)
            }
            Button(.reachy("Done")) {
                model.finish()
                dismiss()
            }
        } footer: {
            Text(.reachy("The robot list finds it on this network by its hardware ID, whatever its address."))
        }
    }

    @ViewBuilder
    private func failed(_ ssid: String, reason: String?) -> some View {
        Section {
            Label(.reachy("The robot could not join"), systemImage: "wifi.exclamationmark")
                .foregroundStyle(Tone.danger.style)
            LabeledContent(.reachy("Network"), value: ssid)
        } footer: {
            Text(.reachy("The robot removed this network and put its own reachy-mini-ap network back up."))
        }
        Section {
            if let reason {
                Text(reason)
                    .font(Typography.consoleLine)
                    .textSelection(.enabled)
            } else {
                Text(.reachy("The robot did not say why."))
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(.reachy("What the robot reported"))
        }
        Section {
            if model.canGoBack, let previous = model.previousNetwork {
                LabeledContent(.reachy("Previous network"), value: previous)
                ReachyActionButton(.reachy("Join the previous network again"), fullWidth: true) {
                    Task { await model.goBack() }
                }
                .disabled(isLocked)
            }
            Button(.reachy("Try again")) { model.editAgain() }
        } footer: {
            if model.canGoBack {
                Text(.reachy("The robot still has the previous network saved, so it needs no password."))
            }
        }
    }

    private func unconfirmed(_ ssid: String) -> some View {
        Section {
            Label(.reachy("The robot did not say how the join ended"), systemImage: "questionmark.circle")
            LabeledContent(.reachy("Network"), value: ssid)
            Button(.reachy("Try again")) { model.editAgain() }
        } footer: {
            Text(
                .reachy(
                    // swiftlint:disable:next line_length
                    "The Bluetooth link failed before the robot answered. The robot can be on the new network or on its own hotspot. Look for it in the robot list."
                )
            )
        }
    }

    private func refused(_ reason: String) -> some View {
        Section {
            ReachyErrorRow(reason)
            Button(.reachy("Try again")) { model.editAgain() }
        } footer: {
            Text(.reachy("It never got as far as trying the network."))
        }
    }
}
