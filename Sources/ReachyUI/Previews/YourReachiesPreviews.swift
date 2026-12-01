import ReachyKit
@testable import ReachyUI
import SwiftUI

#Preview("Your Reachies — signed out") {
    PreviewScene.yourReachies(.signedOut)
}

// Carries an indeterminate ProgressView, so its reference — and, per the note in
// AGENTS.md, a handful of unrelated ones — moves with where in the run it lands.
#Preview("Your Reachies — asking") {
    PreviewScene.yourReachies(.loading)
}

// Nothing online and nothing this device remembers for the account. This is
// where a Lite owner lands, so the state also carries the hint that a Lite robot
// is reached from Nearby and never from here.
#Preview("Your Reachies — none online") {
    PreviewScene.yourReachies(.empty)
}

#Preview("Your Reachies — one online") {
    PreviewScene.yourReachies(.listed([.preview(name: "Reachy Mini")]))
}

#Preview("Your Reachies — several") {
    PreviewScene.yourReachies(.listed([
        .preview(peerID: "p1", name: "Kitchen", hardwareID: "a1b2c3d4e5f60718"),
        .preview(peerID: "p2", name: "Workshop", hardwareID: "b2c3d4e5f6071829", transport: "usb"),
        .preview(
            peerID: "p3",
            name: "Demo unit",
            hardwareID: "c3d4e5f607182930",
            isBusy: true,
            activeApp: "Hand Tracker"
        ),
    ]))
}

// A robot this device remembers and central no longer lists: greyed out, with
// the date central last listed it, and the tips under it. The model's clock is
// `RelayRobotRecord.previewNow`, so "seen 3 days ago" is the same in every capture.
#Preview("Your Reachies — one offline") {
    PreviewScene.yourReachies(.listed(
        [
            .preview(peerID: "p1", name: "Kitchen", hardwareID: "a1b2c3d4e5f60718"),
            .preview(peerID: "p2", name: "Workshop", hardwareID: "b2c3d4e5f6071829", transport: "usb"),
        ],
        offline: [.preview(name: "Studio", hardwareID: "c3d4e5f607182930")]
    ))
}

// Every robot off: the list keeps its rows instead of the empty state. The second
// robot never sent a name, so its hardware id stands in for one.
#Preview("Your Reachies — all offline") {
    PreviewScene.yourReachies(.listed([], offline: [
        .preview(name: "Kitchen", hardwareID: "a1b2c3d4e5f60718", seenBefore: 2 * 60 * 60),
        .preview(name: nil, hardwareID: "b2c3d4e5f6071829", seenBefore: 5 * 7 * 24 * 60 * 60),
    ]))
}

// Not a retry: the same token would be refused again, so the only useful button
// is a fresh sign-in.
#Preview("Your Reachies — session expired") {
    PreviewScene.yourReachies(.needsSignIn)
}

#Preview("Your Reachies — central unreachable") {
    PreviewScene.yourReachies(.failed("Too many requests. Wait a moment before refreshing again."))
}

// The robots did not go away — the request did — so the list stays and the
// failure sits above it.
#Preview("Your Reachies — refresh failed over a list") {
    PreviewScene.yourReachies(
        .listed([.preview(name: "Kitchen")]),
        refreshFailure: "Hugging Face answered 503."
    )
}
