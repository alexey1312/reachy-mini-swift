@testable import ReachyUI

/// Lets a seam reach the model it was given to, for a step that has to happen while
/// the seam runs: a frame that arrives while a reading is on its way.
@MainActor
final class ConversationModelReference {
    var model: ConversationModel?
}

/// How many times a seam ran.
@MainActor
final class SeamCallCount {
    var value = 0
}
