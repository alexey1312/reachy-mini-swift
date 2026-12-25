import SwiftUI

/// A sound that Reachy makes or hears.
///
/// The date is part of the value: a voice at full volume gives the same level each time,
/// and only the date says that it still sounds.
public struct ReachyFaceSound: Equatable, Sendable {
    /// From 0 to 1.
    public let level: Double
    public let date: Date

    public init(level: Double, at date: Date) {
        self.level = level
        self.date = date
    }
}

/// Reachy's face from the app icon, in the pose that says what the robot does.
///
/// It fills the square it is given and is hidden from VoiceOver: the words beside it
/// already give the state, so a caller always has some.
public struct ReachyFace: View {
    private let pose: ReachyFacePose
    private let sound: ReachyFaceSound?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.reachyPreviewMode) private var isPreview

    /// `sound` is the last one of the speaker that the pose is about. Only `listening`
    /// and `speaking` follow it, and it is over when no new one comes.
    public init(_ pose: ReachyFacePose, sound: ReachyFaceSound? = nil) {
        self.pose = pose
        self.sound = sound
    }

    public var body: some View {
        Group {
            if reduceMotion || isPreview {
                ReachyFaceDrawing(frame: pose.still)
            } else {
                LiveReachyFace(pose: pose, sound: sound)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct LiveReachyFace: View {
    let pose: ReachyFacePose
    let sound: ReachyFaceSound?

    @State private var motion: ReachyFaceMotion
    @State private var isRunning = false
    @State private var isVisible = false
    /// How many times a sound woke a face that stood still.
    @State private var wakes = 0

    init(pose: ReachyFacePose, sound: ReachyFaceSound?) {
        self.pose = pose
        self.sound = sound
        _motion = State(initialValue: ReachyFaceMotion(pose: pose, at: .now))
    }

    /// What starts the clock again. A sound is here only when it wakes the face, so a
    /// voice does not restart the task fifteen times a second.
    private struct Trigger: Equatable {
        let pose: ReachyFacePose
        let wakes: Int
        let isVisible: Bool
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isRunning)) { context in
            // A paused timeline keeps its last date, which is a moment before the end.
            ReachyFaceDrawing(frame: isRunning ? motion.frame(at: context.date) : motion.pose.still)
        }
        .onChange(of: pose) { _, pose in
            motion.change(to: pose, at: .now)
            isRunning = isVisible
        }
        .onChange(of: sound) { hear() }
        .onAppear {
            // The clock stood still while the face was away, and a cycle picked up in
            // its middle is a jump.
            motion = ReachyFaceMotion(pose: pose, at: .now)
            hear()
            isVisible = true
        }
        .onDisappear {
            isVisible = false
            isRunning = false
        }
        .task(id: Trigger(pose: pose, wakes: wakes, isVisible: isVisible)) {
            guard isVisible else { return }
            isRunning = true
            while motion.isMoving(at: .now) {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            isRunning = false
        }
    }

    private func hear() {
        motion.hear(sound?.level ?? 0, at: sound?.date ?? .now)
        if !isRunning, motion.isMoving(at: .now) {
            wakes += 1
        }
    }
}

/// One frame of the face, on the disc.
private struct ReachyFaceDrawing: View {
    let frame: ReachyFaceFrame

    @Environment(\.reachyTheme) private var theme

    var body: some View {
        Circle()
            .fill(theme.iconSwatch)
            .overlay {
                Canvas { context, size in
                    draw(in: &context, size: size)
                }
            }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        typealias Geometry = ReachyFaceGeometry
        let scale = min(size.width, size.height) / (2 * Geometry.discRadius)
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -Geometry.discCenter.x, y: -Geometry.discCenter.y)
        context.concatenate(Geometry.headTransform(frame))

        // Back to front, as in the icon: the shell covers the antennas' roots.
        for side in Geometry.Side.allCases {
            context.fill(Geometry.antenna(side, in: frame), with: .color(Ink.dark))
        }
        context.fill(Geometry.shell, with: .color(.white))
        context.translateBy(x: frame.gazeX, y: frame.gazeY)
        context.fill(Geometry.lenses(radius: Geometry.lensRadius), with: .color(Ink.rim))
        context.fill(Geometry.bridge, with: .color(Ink.dark))
        context.fill(Geometry.lenses(radius: Geometry.lensRadius - 16), with: .color(Ink.dark))
        context.fill(Geometry.glints, with: .color(.white))
    }

    /// The icon's own two inks. Not theme colours: the robot does not change with the theme.
    private enum Ink {
        static let dark = Color(hex: 0x1D1D1F)
        static let rim = Color(hex: 0x55565C)
    }
}

/// The robot of `Scripts/render-app-icon/Geometry.swift`, without the lean of the icon.
///
/// A copy by hand, because a script cannot link this module. Change both together.
enum ReachyFaceGeometry {
    enum Side: CGFloat, CaseIterable {
        case left = -1
        case right = 1
    }

    /// Between the head and the antenna tips, so a jump and a low head both have room.
    static let discCenter = CGPoint(x: 512, y: 500)
    static let discRadius: CGFloat = 552

    static let lensRadius: CGFloat = 104

    private static let head = CGRect(x: 188, y: 368, width: 648, height: 456)
    private static let headRadius: CGFloat = 140
    private static let lensCenters = Side.allCases.map { CGPoint(x: 512 + $0.rawValue * 152, y: 604) }
    private static let antennaLength: CGFloat = 300
    private static let antennaTipWidth: CGFloat = 40
    private static let antennaRestAngle = 15.0

    static let shell = RoundedRectangle(cornerRadius: headRadius, style: .continuous).path(in: head)
    static let bridge = Path(CGRect(x: 360, y: 587, width: 304, height: 34))
    static let glints = circles(lensCenters.map { CGPoint(x: $0.x - 38, y: $0.y - 38) }, radius: 27)

    static func lenses(radius: CGFloat) -> Path {
        circles(lensCenters, radius: radius)
    }

    /// The head turns about the middle of its lower edge, where the neck is.
    static func headTransform(_ frame: ReachyFaceFrame) -> CGAffineTransform {
        CGAffineTransform(translationX: head.midX + frame.x, y: head.maxY + frame.y)
            .rotated(by: frame.tilt * .pi / 180)
            .translatedBy(x: -head.midX, y: -head.maxY)
    }

    static func antenna(_ side: Side, in frame: ReachyFaceFrame) -> Path {
        var path = Path()
        path.addPath(capsule(from: 0, to: 274, width: 28))
        path.addPath(capsule(from: 190, to: antennaLength, width: antennaTipWidth))
        return path.applying(antennaTransform(side, in: frame))
    }

    /// How far from the middle of the disc the outermost part of the face is.
    static func reach(of frame: ReachyFaceFrame) -> CGFloat {
        let transform = headTransform(frame)
        func distance(_ point: CGPoint, _ radius: CGFloat) -> CGFloat {
            let place = point.applying(transform)
            return hypot(place.x - discCenter.x, place.y - discCenter.y) + radius
        }
        let tips = Side.allCases.map { side in
            let end = CGPoint(x: 0, y: -(antennaLength - antennaTipWidth / 2))
            return distance(end.applying(antennaTransform(side, in: frame)), antennaTipWidth / 2)
        }
        let inner = head.insetBy(dx: headRadius, dy: headRadius)
        let corners = [inner.minX, inner.maxX].flatMap { x in
            [inner.minY, inner.maxY].map { distance(CGPoint(x: x, y: $0), headRadius) }
        }
        return (tips + corners).max() ?? 0
    }

    private static func antennaTransform(_ side: Side, in frame: ReachyFaceFrame) -> CGAffineTransform {
        let lean = side == .left ? frame.leftAntenna : frame.rightAntenna
        return CGAffineTransform(translationX: 512 + side.rawValue * 178, y: head.minY + 48)
            .rotated(by: side.rawValue * (antennaRestAngle + lean) * .pi / 180)
    }

    private static func capsule(from start: CGFloat, to end: CGFloat, width: CGFloat) -> Path {
        Path(
            roundedRect: CGRect(x: -width / 2, y: -end, width: width, height: end - start),
            cornerRadius: width / 2
        )
    }

    private static func circles(_ centers: [CGPoint], radius: CGFloat) -> Path {
        var path = Path()
        for center in centers {
            path.addEllipse(in: CGRect(
                x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius
            ))
        }
        return path
    }
}
