import ReachyDesign
import SwiftUI

/// Eight families around a circle, three strengths from the centre out:
/// strong nearest the centre, as on Plutchik's wheel.
///
/// Every cell is a button of its own, with its sector as its hit shape, so VoiceOver
/// reads each one as "Joy, Strong" and a finger lands only on the sector it touches.
struct EmotionWheel: View {
    let grouping: EmotionCatalogue.Grouping
    let isEnabled: Bool
    /// The display name of the last move this screen asked for, in the centre.
    let lastPlayed: String?
    /// The sector of the move that the robot plays now. Nil lights nothing.
    var playing: EmotionCell?
    let play: (EmotionCell) -> Void

    /// Where each ring starts and ends, as a fraction of the radius. The centre is
    /// the hole that names the last move.
    private static let rings: [EmotionIntensity: ClosedRange<Double>] = [
        .strong: 0.30 ... 0.53,
        .medium: 0.53 ... 0.76,
        .mild: 0.76 ... 1.0,
    ]

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                ForEach(EmotionFamily.allCases, id: \.self) { family in
                    ForEach(EmotionIntensity.allCases, id: \.self) { intensity in
                        cellButton(EmotionCell(family, intensity), side: side)
                    }
                }
                centre(side: side)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func cellButton(_ cell: EmotionCell, side: CGFloat) -> some View {
        let sector = Self.sector(for: cell)
        let hasMoves = !grouping.moves(in: cell).isEmpty
        let isPlaying = cell == playing
        return Button {
            play(cell)
        } label: {
            ZStack {
                sector
                    .fill(Self.colour(of: cell.family).opacity(
                        isPlaying ? 1 : Self.opacity(of: cell.intensity, hasMoves: hasMoves)
                    ))
                sector
                    .stroke(.background, lineWidth: 2)
                if cell.intensity == .medium {
                    familyLabel(cell.family, side: side)
                        // The full colour is light in both appearances, and white is lost on it.
                        .foregroundStyle(isPlaying ? AnyShapeStyle(Color.black) : AnyShapeStyle(.primary))
                }
            }
            .contentShape(sector)
            .animation(Motion.stateChange, value: isPlaying)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || !hasMoves)
        .accessibilityLabel(Text(cell.family.title))
        .accessibilityValue(Text(cell.intensity.title))
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
    }

    /// The family's name in the middle ring, upright rather than along the arc: a word
    /// set on a curve is harder to read than one that sits level.
    private func familyLabel(_ family: EmotionFamily, side: CGFloat) -> some View {
        let radius = side / 2 * 0.645
        let angle = Self.midAngle(of: family)
        // The chord of the middle ring's sector, so a long word shrinks rather than
        // spilling into its neighbours.
        let width = 2 * radius * sin(Double.pi / Double(EmotionFamily.allCases.count))
        return Text(family.title)
            .font(Typography.status)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: width)
            .position(
                x: side / 2 + radius * cos(angle.radians),
                y: side / 2 + radius * sin(angle.radians)
            )
            .accessibilityHidden(true)
    }

    func centre(side: CGFloat) -> some View {
        let diameter = side * Self.rings[.strong, default: 0.3 ... 0.5].lowerBound
        // The diagonal of the label must fit inside the hole.
        let labelSide = (diameter / sqrt(2)).rounded(.down)
        return centreText
            .font(Typography.status)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .frame(width: labelSide, height: labelSide)
    }

    /// The move's own name: the robot's file stem, which no catalogue translates.
    private var centreText: Text {
        if let lastPlayed {
            Text(verbatim: MovesModel.displayName(lastPlayed))
        } else {
            Text(.reachy("Tap a feeling"))
        }
    }

    // MARK: Geometry

    /// Joy at the top, then clockwise in Plutchik's order.
    static func midAngle(of family: EmotionFamily) -> Angle {
        .degrees(-90 + Double(family.rawValue) * 360 / Double(EmotionFamily.allCases.count))
    }

    static func sector(for cell: EmotionCell) -> AnnularSector {
        let half = 180 / Double(EmotionFamily.allCases.count)
        let mid = midAngle(of: cell.family).degrees
        let ring = rings[cell.intensity, default: 0 ... 1]
        return AnnularSector(
            start: .degrees(mid - half),
            end: .degrees(mid + half),
            inner: ring.lowerBound,
            outer: ring.upperBound
        )
    }

    // MARK: Colour

    /// One hue per family, round the colour circle in the wheel's own order, the way
    /// Plutchik coloured his. A one-off of this screen, so it stays here (rule 10).
    static func colour(of family: EmotionFamily) -> Color {
        Color(
            hue: Double(family.rawValue) / Double(EmotionFamily.allCases.count) * 0.85 + 0.12,
            saturation: 0.6,
            brightness: 0.95
        )
    }

    /// Stronger is more opaque. Light enough at every strength that `.primary` text
    /// reads on it in both appearances. A cell with no moves on this robot is faint.
    static func opacity(of intensity: EmotionIntensity, hasMoves: Bool) -> Double {
        guard hasMoves else { return 0.08 }
        return switch intensity {
        case .mild: 0.25
        case .medium: 0.4
        case .strong: 0.6
        }
    }
}

/// A slice of a ring: the part of the annulus between two angles.
struct AnnularSector: Shape {
    let start: Angle
    let end: Angle
    /// Fractions of the radius.
    let inner: Double
    let outer: Double

    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        path.addArc(center: centre, radius: radius * outer, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: centre, radius: radius * inner, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}
