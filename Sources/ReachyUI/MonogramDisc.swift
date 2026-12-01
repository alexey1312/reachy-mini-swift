import SwiftUI

/// A letter on a tinted disc: an account with no picture, and a personality.
///
/// One view for the two, because rule 10 asks for one at the second consumer.
struct MonogramDisc: View {
    let text: String
    var size: CGFloat = 32

    /// A third tier, because the toolbar's avatar is symbol-sized: a `.subheadline`
    /// letter nearly fills a 16 pt disc.
    private var font: Font {
        switch size {
        case ..<20: .caption2
        case ..<30: .subheadline
        default: .headline
        }
    }

    var body: some View {
        Circle()
            .fill(.tint.opacity(0.2))
            .overlay {
                Text(text.prefix(1).uppercased())
                    .font(font)
            }
            .frame(width: size, height: size)
    }
}
