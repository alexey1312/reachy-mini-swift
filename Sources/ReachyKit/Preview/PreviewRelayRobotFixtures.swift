#if DEBUG
    import Foundation

    public extension RelayRobotRecord {
        /// The "now" every offline preview is drawn at. Fixed, so "seen 3 days ago" is
        /// the same words in every capture.
        static let previewNow = Date(timeIntervalSince1970: 1_800_000_000)

        /// On the record rather than on `YourReachiesModel`: Prefire copies a preview body
        /// into a generated file, where a leading-dot call resolves against the array's
        /// element type.
        static func preview(
            name: String? = "Reachy Mini",
            hardwareID: String = "d4e5f60718293a4b",
            seenBefore interval: TimeInterval = 3 * 24 * 60 * 60
        ) -> RelayRobotRecord {
            RelayRobotRecord(hardwareID: hardwareID, name: name, lastSeen: previewNow.addingTimeInterval(-interval))
        }
    }
#endif
