import CryptoKit
import Foundation
@testable import ReachyKit

/// A robot answering just enough of the GATT protocol to drive the onboarding flow. The
/// real service is Linux/BlueZ, so nothing simulates it — this replays the exchange.
///
/// Proxied commands answer on the read rather than acking and notifying: the pump's
/// two-phase path is covered in `ReachyKitTests`, and repeating it here would only make
/// these tests about the pump.
final class StubBLETransport: BLETransport, @unchecked Sendable {
    private let lock = NSLock()
    private var writes: [String] = []
    private var response = ""
    private var values: [BLECharacteristicID: String] = [:]
    private var notificationContinuation: AsyncStream<Data>.Continuation?
    private var eventContinuation: AsyncStream<BLETransportEvent>.Continuation?
    private var connects: [UUID] = []
    private var disconnects = 0
    private var journalStarts = 0
    private var scanRequests = 0
    private var queuedStatuses: [String] = []
    private var linkLost = false
    private var losesLinkAfterNextRead = false

    var availability: BLEAvailability = .ready
    var discovered: [BLEPeripheralSnapshot] = []
    var maximumWriteLength = 512
    var attributeWriteLength = 512
    /// The code this robot accepts. Case-sensitive, like the real comparison.
    var pin = "4A7f9"
    var scanReply = #"["Home","Cafe"]"#
    /// What the network-status characteristic reads back once a sealed password has been
    /// accepted. Left nil, the robot never comes up — which is what a wrong Wi-Fi
    /// password looks like from here.
    var networkStatusAfterJoin: String?
    /// Read back one per read of the network-status characteristic once a sealed password
    /// has been accepted. The last one stays, the way the robot's value stays between refreshes.
    var networkStatusesAfterJoin: [String] = []
    /// The networks `WIFI_STATUS` lists. Nil echoes the command back, so the read fails.
    var savedNetworks: [String]?
    /// What `WIFI_STATUS` reports beside the list: the mode, the network by name and the
    /// reason the last join failed. A join changes all three, the way the robot's do.
    var reportedMode = "hotspot"
    var reportedNetwork: String?
    var reportedError: String?
    /// Networks a sealed password fails on, with the reason the robot reports. The robot
    /// removes such a network and raises its own hotspot again.
    var unjoinable: [String: String] = [:]
    /// The robot's 300 s ran out: the Wi-Fi commands that need the session refuse until a
    /// correct PIN opens a new one.
    var sessionEnded = false
    /// What `connect` throws, the way CoreBluetooth fails a link with a stale pairing.
    var connectError: (any Error)?
    /// What every command write throws, the way CoreBluetooth fails one with a stale pairing.
    var writeError: (any Error)?
    /// Where a join loses the link. The robot has the password either way, and nothing it
    /// says after that point arrives. The next connect brings the link back.
    var losesLinkOnJoin: LinkLoss?

    /// Runs after the robot has the sealed password and before the write returns, so a
    /// test can act in the moment when the join has not started to wait yet.
    var afterTheSealedPassword: (@Sendable () async -> Void)?
    /// Runs before each read of the network-status characteristic, which is the first
    /// thing that a join does.
    var beforeAStatusRead: (@Sendable () async -> Void)?

    enum LinkLoss {
        /// The robot's reply to the sealed password does not arrive.
        case beforeTheReply
        /// The reply arrives, and every poll after it fails.
        case afterTheReply
    }

    /// Handed out one per `JOURNAL_READ`, then empty — which is what a quiet robot reads
    /// back, not an error.
    var journalChunks: [String] = []
    /// Makes this many reads fail the way a robot whose `journalctl` has exited does.
    /// It answers again once `JOURNAL_START` has respawned it.
    var journalStopsAfter: Int?
    /// A daemon 1.10.0 robot, which answers `SET_NAME`. Left false, it echoes the
    /// command back the way a 1.9.x robot does.
    var namesItself = false
    /// What `UPDATE_CHECK` answers. Nil echoes it back, the way a Bluetooth service with no
    /// update commands does — which is also why every flow test before the update step
    /// goes straight on to the handoff.
    var updateCheckReply: String?
    var updateStartReply: String?
    /// Handed out one per `UPDATE_INFO`; the last one stays.
    var updateInfoReplies: [String] = []
    /// A robot from 1.10.0, which answers `PRE`. Left false, it echoes `UPDATE_CHECK PRE`
    /// and `UPDATE_START PRE` back the way 1.8.x and 1.9.x do.
    var understandsPreRelease = false
    /// The link drops at this `UPDATE_INFO`, counting from zero: the new daemon restarted
    /// the Bluetooth service. Every write after it fails.
    var dropsLinkAtUpdateInfo: Int?
    private var updateInfoCount = 0
    private var linkDropped = false

    init(
        hardwareID: String = "a1b2c3d4e5f60718",
        networkStatus: String = "HOTSPOT [wlan0] 10.42.0.1",
        availableCommands: String = "RESTART_DAEMON, HOTSPOT, WIFI_RESET, SOFTWARE_RESET"
    ) {
        values[.hardwareID] = hardwareID
        values[.networkStatus] = networkStatus
        values[.availableCommands] = availableCommands
    }

    /// The robot this stub is: change it between two connects to stand in for another one.
    var hardwareID: String? {
        get { lock.withLock { values[.hardwareID] } }
        set { lock.withLock { values[.hardwareID] = newValue } }
    }

    var writtenCommands: [String] {
        lock.withLock { writes }
    }

    var connectedIDs: [UUID] {
        lock.withLock { connects }
    }

    var disconnectCount: Int {
        lock.withLock { disconnects }
    }

    var journalStartCount: Int {
        lock.withLock { journalStarts }
    }

    var scanRequestCount: Int {
        lock.withLock { scanRequests }
    }

    /// An event emitted before the link subscribes is lost, so a test waits on this first.
    var isObservingEvents: Bool {
        lock.withLock { eventContinuation != nil }
    }

    func emit(_ event: BLETransportEvent) {
        lock.withLock { eventContinuation }?.yield(event)
    }

    func advertise(_ peripherals: [BLEPeripheralSnapshot]) {
        discovered = peripherals
        lock.withLock { eventContinuation }?.yield(.discoveredChanged(peripherals))
    }

    /// The real adapter's rule, so a test of the flow fails with it.
    func startScan() throws {
        guard !CoreBluetoothTransport.refusesScan(in: availability) else {
            throw BLETransportError.unavailable(availability)
        }
        lock.withLock { scanRequests += 1 }
    }

    func stopScan() {}

    func connect(_ id: UUID) async throws {
        if let connectError {
            throw connectError
        }
        lock.withLock {
            connects.append(id)
            linkLost = false
        }
    }

    func disconnect() {
        lock.withLock { disconnects += 1 }
    }

    func setNotify(_: Bool, for _: BLECharacteristicID) async throws {}

    func write(_ payload: Data, to _: BLECharacteristicID) async throws {
        if let writeError {
            throw writeError
        }
        let command = String(bytes: payload, encoding: .utf8) ?? ""
        let drops: Bool = try lock.withLock {
            guard !linkLost else { throw BLETransportError.notConnected }
            writes.append(command)
            if linkDropped || dropsLink(at: command) {
                linkDropped = true
                return true
            }
            response = reply(to: command)
            return false
        }
        if drops {
            emit(.disconnected(reason: "The robot disconnected.", failure: nil))
            throw BLETransportError.notConnected
        }
        if command.hasPrefix("WIFI_CONNECT_ENC ") {
            await afterTheSealedPassword?()
        }
    }

    /// Called under `lock`.
    private func dropsLink(at command: String) -> Bool {
        guard command.hasPrefix("UPDATE_INFO ") else { return false }
        defer { updateInfoCount += 1 }
        return updateInfoCount == dropsLinkAtUpdateInfo
    }

    func read(_ characteristic: BLECharacteristicID) async throws -> Data {
        if characteristic == .networkStatus {
            await beforeAStatusRead?()
        }
        return try lock.withLock {
            guard !linkLost else { throw BLETransportError.notConnected }
            if losesLinkAfterNextRead {
                losesLinkAfterNextRead = false
                linkLost = true
            }
            if characteristic == .networkStatus, !queuedStatuses.isEmpty {
                values[.networkStatus] = queuedStatuses.removeFirst()
            }
            let text = characteristic == .response ? response : values[characteristic]
            guard let text else { throw BLETransportError.characteristicMissing(characteristic) }
            return Data(text.utf8)
        }
    }

    func notifications() -> AsyncStream<Data> {
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        lock.withLock { notificationContinuation = continuation }
        return stream
    }

    func events() -> AsyncStream<BLETransportEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: BLETransportEvent.self)
        lock.withLock { eventContinuation = continuation }
        return stream
    }

    /// Called under `lock`. Nil for anything that is not a journal command.
    private func journalReply(to command: String) -> String? {
        switch command {
        case "JOURNAL_START":
            journalStarts += 1
            // Respawns a journal that had died; a healthy one is unaffected, so the
            // countdown a test armed survives the console's own opening START.
            if journalStopsAfter == 0 {
                journalStopsAfter = nil
            }
            return "OK: Journal streaming started"
        case "JOURNAL_READ":
            if let remaining = journalStopsAfter {
                guard remaining > 0 else { return "ERROR: Journal not running" }
                journalStopsAfter = remaining - 1
            }
            return journalChunks.isEmpty ? "" : journalChunks.removeFirst()
        case "JOURNAL_STOP":
            return "OK: Journal streaming stopped"
        default:
            return nil
        }
    }

    /// Called under `lock`.
    private func reply(to command: String) -> String {
        if command == "PING" {
            return "PONG"
        }
        if let code = command.dropPrefixIfPresent("PIN_") {
            guard code == pin else { return "ERROR: Incorrect PIN" }
            sessionEnded = false
            return "OK: Authenticated"
        }
        if sessionEnded, command == "WIFI_SCAN" || command.hasPrefix("WIFI_CONNECT_ENC ") {
            return "ERROR: Not connected. Please authenticate first."
        }
        if command == "WIFI_KEYEX" {
            let key = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
            return #"{"kid":"k1","pk":"\#(key)","alg":"\#(WiFiProvisioningKey.supportedAlgorithm)"}"#
        }
        if command == "WIFI_SCAN" {
            return scanReply
        }
        if command == "WIFI_STATUS", let savedNetworks {
            return reportedStatus(known: savedNetworks)
        }
        if namesItself, let name = command.dropPrefixIfPresent("SET_NAME ") {
            return "OK: Named \(name)"
        }
        if let reply = journalReply(to: command) ?? updateReply(to: command) {
            return reply
        }
        if let json = command.dropPrefixIfPresent("WIFI_CONNECT_ENC ") {
            applyJoin(of: Self.sealedSSID(in: json))
            loseTheLinkIfAsked()
            return "OK: Connecting"
        }
        return "ECHO: \(command)"
    }

    /// Called under `lock`. Nil echoes the command back.
    private func updateReply(to command: String) -> String? {
        guard command.hasPrefix("UPDATE_") else { return nil }
        if sessionEnded {
            return "ERROR: Not connected. Please authenticate first."
        }
        switch command {
        case "UPDATE_CHECK PRE":
            return understandsPreRelease ? updateCheckReply : nil
        case "UPDATE_START PRE":
            return understandsPreRelease ? updateStartReply : nil
        case "UPDATE_CHECK":
            return updateCheckReply
        case "UPDATE_START":
            return updateStartReply
        default:
            guard command.hasPrefix("UPDATE_INFO "), let first = updateInfoReplies.first else { return nil }
            if updateInfoReplies.count > 1 {
                updateInfoReplies.removeFirst()
            }
            return first
        }
    }

    /// Called under `lock`. The robot's side of a join: on the network and saved, or back
    /// on its hotspot with the network removed and a reason.
    private func applyJoin(of ssid: String?) {
        if let ssid, let reason = unjoinable[ssid] {
            reportedMode = "hotspot"
            reportedNetwork = "Hotspot"
            reportedError = reason
            savedNetworks?.removeAll { $0 == ssid }
            values[.networkStatus] = "HOTSPOT [wlan0] 10.42.0.1"
            return
        }
        reportedMode = "wlan"
        reportedNetwork = ssid
        reportedError = nil
        if let ssid, savedNetworks?.contains(ssid) == false {
            savedNetworks?.append(ssid)
        }
        if let joined = networkStatusAfterJoin {
            values[.networkStatus] = joined
        }
        queuedStatuses = networkStatusesAfterJoin
    }

    /// Called under `lock`, once the robot has the sealed password.
    private func loseTheLinkIfAsked() {
        switch losesLinkOnJoin {
        case .beforeTheReply: linkLost = true
        case .afterTheReply: losesLinkAfterNextRead = true
        case nil: break
        }
    }

    /// Called under `lock`.
    private func reportedStatus(known: [String]) -> String {
        let status: [String: Any] = [
            "mode": reportedMode,
            "connected": reportedNetwork ?? NSNull(),
            "known": known,
            "error": reportedError ?? NSNull(),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: status)) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// The SSID travels in the clear beside the sealed password, as AAD.
    private static func sealedSSID(in json: String) -> String? {
        let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
        return (object as? [String: Any])?["ssid"] as? String
    }
}

private extension String {
    func dropPrefixIfPresent(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}
