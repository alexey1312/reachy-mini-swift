@testable import ReachyDesign
import SwiftUI

// The still frame of every pose, large and at the size of the conversation strip. A capture
// runs in preview mode, so it holds the poses and nothing of the motion: `ReachyFaceTests`
// has that half.

#Preview("Design — face", traits: .sizeThatFitsLayout) {
    TokenGallery(title: "Face") {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(108)), count: 3), spacing: Space.lg) {
            ForEach(ReachyFacePose.allCases, id: \.self) { pose in
                VStack(spacing: Space.xs) {
                    HStack(alignment: .bottom, spacing: Space.xs) {
                        ReachyFace(pose).frame(width: 72)
                        ReachyFace(pose).frame(width: 32)
                    }
                    Text(verbatim: "\(pose)")
                        .font(Typography.consoleLine)
                }
            }
        }
    }
}
