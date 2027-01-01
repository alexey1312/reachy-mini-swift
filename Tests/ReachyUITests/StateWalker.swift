/// Visits every node that the moves can reach, the nearest first, so the first
/// violation has the shortest trace. The nodes hold the real state of a real
/// reducer; only the world around it is written by hand.
struct StateWalker<Node: Hashable> {
    typealias Rule = (name: String, holds: (Node) -> Bool)

    struct Report {
        var nodes = 0
        /// The rule that failed, or nil.
        var brokenRule: String?
        /// The labels of the moves from the start to the violation.
        var trace: [String] = []
        /// The goals no node reached. A rule about a thing that never happens proves nothing.
        var missedGoals: [String] = []
        /// False when the walk stopped at the limit. Then "no violation" is not a result.
        var isComplete = false
    }

    let moves: (Node) -> [(label: String, node: Node)]
    let rules: [Rule]
    let goals: [Rule]
    var limit = 400_000

    func walk(from start: Node) -> Report {
        var report = Report()
        var nodes = [start]
        var seen: Set = [start]
        var origins: [(parent: Int, label: String)?] = [nil]
        var openGoals = goals
        var index = 0
        while index < nodes.count {
            let node = nodes[index]
            openGoals.removeAll { $0.holds(node) }
            report.nodes = nodes.count
            report.missedGoals = openGoals.map(\.name)
            if let broken = rules.first(where: { !$0.holds(node) }) {
                report.brokenRule = broken.name
                var current = index
                while let origin = origins[current] {
                    report.trace.insert(origin.label, at: 0)
                    current = origin.parent
                }
                return report
            }
            for move in moves(node) where seen.insert(move.node).inserted {
                guard nodes.count < limit else { return report }
                nodes.append(move.node)
                origins.append((index, move.label))
            }
            index += 1
        }
        report.isComplete = true
        return report
    }
}
