import ReachyDesign
import SwiftUI

/// A list that is empty with nothing wrong: Reachy's face in place of a grey symbol.
///
/// Not for a failure, a filter or a search. Those keep a symbol that says what stands
/// between the reader and the rows, and a calm face there would say that all is well.
struct EmptyListView: View {
    let title: LocalizedStringResource
    let description: LocalizedStringResource?

    init(_ title: LocalizedStringResource, description: LocalizedStringResource? = nil) {
        self.title = title
        self.description = description
    }

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                ReachyFace(.neutral)
                    .frame(width: Metrics.side, height: Metrics.side)
            }
        } description: {
            if let description {
                Text(description)
            }
        }
    }

    private enum Metrics {
        static let side: CGFloat = 72
    }
}
