import Foundation
import Observation
import ReachyDesign
import ReachyKit

/// Moves a robot that is already set up to another Wi-Fi network, over the recovery
/// console's Bluetooth link.
///
/// The join is onboarding's (`BLELink.join`). What this adds is what a robot that is
/// already set up needs: the network it is on now, the networks it has saved, and a way
/// back when the new one fails. A failed join does not put the robot back where it was:
/// the robot removes the network it could not join and raises its own hotspot. The
/// network it left is still saved, so going back is a second join with no password.
@MainActor
@Observable
final class BLEWiFiModel {
    enum Phase: Equatable {
        case editing
        case joining(ssid: String)
        /// On the network. `address` is nil until the robot reports one there.
        case joined(ssid: String, address: String?)
        /// The robot tried the network and went back to its own hotspot. `reason` is what
        /// it reported, when it reported anything.
        case failed(ssid: String, reason: String?)
        /// The robot refused the request before it tried the network, so it is still on
        /// the network it was on.
        case refused(String)
        /// The Bluetooth link failed after the password went out, before the robot said how
        /// the join ended. The robot can be on the new network or on its own hotspot.
        case unconfirmed(ssid: String)
    }

    private(set) var phase: Phase = .editing
    private(set) var isReading = false
    private(set) var isScanning = false
    private(set) var hasScanned = false
    /// Set when the robot gave no account of its Wi-Fi, so its saved networks are unknown.
    private(set) var readFailure: String?
    private(set) var scanFailure: String?
    /// The network the robot was on when the reader sent it to another one. It stays
    /// saved on the robot when the other one fails, which is what makes going back work.
    private(set) var previousNetwork: String?
    /// The status was read on this link since the last script. A script can change the
    /// network, and a new link is a new session, so both clear it. A read that failed does
    /// not set it, so the next unlock or the next open of the sheet asks again.
    private(set) var statusIsCurrent = false

    /// Nil means "Other network…", which is a required choice: the robot fits only a
    /// handful of names into one Bluetooth message.
    var selected: String?
    var manualSSID = ""
    var password = ""

    /// Called when the robot has no PIN session for this link any more. The console asks
    /// for the code again, and this model keeps what the reader chose.
    var onSessionEnded: (@MainActor () -> Void)?

    private let link: BLELink
    /// Counts the sends. `stop()` counts one too, so a join that the closed console cut
    /// off cannot write its ending over the reset screen.
    private var sends = 0

    init(link: BLELink) {
        self.link = link
    }

    // MARK: - Derived state

    var status: WiFiStatus? {
        link.networkStatus
    }

    /// The robot's address on the network it is on. Nil in hotspot mode: an address there
    /// is the robot's own `10.42.0.1`, which only a phone on that hotspot can use.
    var address: String? {
        currentNetwork == nil ? nil : link.robotAddress
    }

    /// Nil when the robot did not say, which is not the same as an empty list.
    var savedNetworks: [String]? {
        link.savedNetworks
    }

    /// The network the robot is on, by name. Only `WIFI_STATUS` names it, and in hotspot
    /// mode it names the hotspot's own connection, which is not a network to show.
    var currentNetwork: String? {
        guard status?.mode == .wlan else { return nil }
        return status?.connected
    }

    /// The networks to offer: saved ones first, then what a scan found. The network the
    /// robot is on is left out, because joining it again changes nothing.
    var choices: [String] {
        let saved = savedNetworks ?? []
        let scanned = link.networks.filter { !saved.contains($0) }
        return (saved + scanned).filter { $0 != currentNetwork }
    }

    /// A name from the robot's list goes out as the robot spelled it: an SSID can start or
    /// end with a space. Only a typed name is trimmed.
    var ssid: String {
        selected ?? manualSSID.trimmingCharacters(in: .whitespaces)
    }

    /// A network the robot has saved needs no password: the robot joins it again with the
    /// one it keeps, and ignores what is sent.
    var chosenNetworkIsSaved: Bool {
        !ssid.isEmpty && savedNetworks?.contains(ssid) == true
    }

    var isJoining: Bool {
        if case .joining = phase {
            return true
        }
        return false
    }

    var isBusy: Bool {
        isReading || isScanning || isJoining
    }

    var canJoin: Bool {
        phase == .editing && !isBusy && !ssid.isEmpty && (!password.isEmpty || chosenNetworkIsSaved)
    }

    /// After a failed join the robot is on its hotspot, and the network it left is still
    /// saved. Not after a failed return to that same network: the robot has removed it.
    var canGoBack: Bool {
        guard case let .failed(ssid, _) = phase, let previousNetwork else { return false }
        return previousNetwork != ssid
    }

    // MARK: - Actions

    /// Reads the status once per PIN session. Popping back from the change screen would
    /// otherwise read it again, and the characteristic can still show the old address.
    func loadStatusIfNeeded() async {
        guard !statusIsCurrent else { return }
        await refreshStatus()
    }

    func refreshStatus() async {
        guard !isReading, hasSession() else { return }
        isReading = true
        defer { isReading = false }
        let reported = await link.refreshWiFiStatus()
        guard hasSession() else { return }
        statusIsCurrent = reported
        readFailure = reported ? nil : String(
            localized: .reachy("The robot did not say which networks it has saved. You can still type a network name.")
        )
        settleSelection()
    }

    /// Scans only when asked: a scan takes the robot up to 15 s, and the saved networks are
    /// usually the answer.
    func scan() async {
        guard !isScanning, hasSession() else { return }
        isScanning = true
        defer { isScanning = false }
        if await link.refreshNetworks() {
            hasScanned = true
            scanFailure = nil
        } else if hasSession() {
            scanFailure = link.lastError
        }
        settleSelection()
    }

    func join() async {
        guard canJoin, hasSession() else { return }
        await send(ssid: ssid, password: password, leaving: currentNetwork)
    }

    /// Sends the robot back to the network it left, which it still has saved.
    func goBack() async {
        guard canGoBack, let previousNetwork, hasSession() else { return }
        await send(ssid: previousNetwork, password: "", leaving: nil)
    }

    /// Back to the choice, with the password kept: the likely correction is one character.
    func editAgain() {
        phase = .editing
        settleSelection()
    }

    /// The reader is done with this change.
    func finish() {
        phase = .editing
        password = ""
        selected = nil
        manualSSID = ""
        settleSelection()
    }

    /// The status may no longer hold, so the next unlock reads it again.
    func forgetStatus() {
        statusIsCurrent = false
    }

    /// The console went away. The password is the one thing worth clearing at once.
    func stop() {
        sends += 1
        password = ""
        phase = .editing
        statusIsCurrent = false
    }

    /// The console linked another robot. Nothing the reader chose for the first robot is
    /// meant for this one, so the form starts again.
    func reset() {
        stop()
        selected = nil
        manualSSID = ""
        previousNetwork = nil
        readFailure = nil
        scanFailure = nil
        hasScanned = false
    }

    // MARK: - Internals

    private func send(ssid: String, password: String, leaving current: String?) async {
        if let current {
            previousNetwork = current
        }
        phase = .joining(ssid: ssid)
        sends += 1
        let send = sends
        do {
            let outcome = try await link.join(ssid: ssid, password: password)
            guard send == sends else { return }
            switch outcome {
            case let .joined(status, address):
                self.password = ""
                phase = .joined(ssid: status.connected ?? ssid, address: address)
            case let .gaveUp(last) where Self.reportsFailure(last):
                phase = .failed(ssid: ssid, reason: last?.error)
            case .gaveUp:
                unconfirmed(ssid)
            }
        } catch {
            guard send == sends else { return }
            guard (error as? BLECommandError) != .notAuthenticated else {
                // The editor holds what went out, so "send again" sends the same network:
                // after "Join the previous network again" that is the previous network.
                selected = ssid
                self.password = password
                phase = .editing
                settleSelection()
                onSessionEnded?()
                return
            }
            guard Self.isRefusal(error) else {
                unconfirmed(ssid)
                return
            }
            phase = .refused((error as? any LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Nothing says how the join ended, so the next unlock reads the status again.
    private func unconfirmed(_ ssid: String) {
        phase = .unconfirmed(ssid: ssid)
        statusIsCurrent = false
    }

    /// Whether the robot said that the join failed: it gave a reason, or it is back on its
    /// own hotspot. A budget that ran out with no such reading says nothing about it.
    private static func reportsFailure(_ last: WiFiStatus?) -> Bool {
        last?.error != nil || last?.mode == .hotspot
    }

    /// Whether a join that threw says what the robot did. The robot's own refusal does, and
    /// so does a payload that this side never sent. A link that failed does not: the robot
    /// can have the password and be joining while its reply is lost.
    private static func isRefusal(_ error: any Error) -> Bool {
        if error is BLECommandError {
            return true
        }
        if case .payloadTooLong = error as? BLETransportError {
            return true
        }
        return false
    }

    /// False, and the console asked for the code, when the robot has no session for this
    /// link: its 300 s ran out, a script cleared the local mirror, or the robot refused a
    /// command for want of one.
    private func hasSession() -> Bool {
        guard link.pin.isAuthenticated() else {
            onSessionEnded?()
            return false
        }
        return true
    }

    /// Picks the first network to offer when nothing is chosen yet, and moves a choice
    /// that left the list into the typed name, so the picker never holds a value it lists
    /// nowhere.
    private func settleSelection() {
        if let selected, !choices.contains(selected) {
            self.selected = nil
            manualSSID = selected
        }
        if selected == nil, manualSSID.isEmpty {
            selected = choices.first
        }
    }
}

#if DEBUG
    extension BLEWiFiModel {
        /// Sets the state a preview draws. The link supplies the robot's own account.
        func preview(
            phase: Phase = .editing,
            selected: String? = nil,
            manualSSID: String = "",
            password: String = "",
            previousNetwork: String? = nil,
            readFailure: String? = nil,
            hasScanned: Bool = false
        ) {
            self.phase = phase
            self.selected = selected
            self.manualSSID = manualSSID
            self.password = password
            self.previousNetwork = previousNetwork
            self.readFailure = readFailure
            self.hasScanned = hasScanned
            statusIsCurrent = true
        }
    }
#endif
