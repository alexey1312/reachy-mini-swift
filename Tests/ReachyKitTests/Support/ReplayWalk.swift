import Foundation

/// One run of the real code, from the start. The walk makes a new one for each path.
@MainActor
protocol WalkRun {
    associatedtype Key: Hashable & Sendable
    var key: Key { get }
    var moves: [String] { get }
    func apply(_ move: String) async
    func finish() async
}

extension WalkRun {
    /// Waits until nothing changes for a number of readings, and for the time that they take.
    ///
    /// The time alone is not enough. On a loaded computer it runs out between two readings,
    /// while the code under test did not get its turn, and the walk then misses states.
    func settle(readings: @MainActor () -> Int) async {
        var last = key
        var quiet = 0
        var since = ContinuousClock.now
        while quiet < readings() || ContinuousClock.now - since < .milliseconds(5) * readings() {
            try? await Task.sleep(for: .milliseconds(5))
            let next = key
            quiet += 1
            if next != last {
                last = next
                quiet = 0
                since = .now
            }
        }
    }
}

typealias WalkRule<Key> = (name: String, holds: @MainActor (Key) -> Bool)

private struct ReplayNode<Key: Sendable>: Sendable {
    var path: [String]
    var key: Key
    var moves: [String]
}

struct ReplayReport {
    var nodes = 1
    var depth = 0
    var trace: [String]?
    /// The rule that the trace breaks.
    var rule: String?
    var missed: [String] = []
    /// Of five more replays of the trace, how many break the rule again.
    var repeated = 0
    var isComplete = false
}

/// Visits each state that the moves can reach, the nearest first.
/// The code under test cannot be copied, so the walk keeps paths and plays each one again.
@MainActor
func replayWalk<Run: WalkRun>(
    _ label: String,
    rules: [WalkRule<Run.Key>],
    goals: [WalkRule<Run.Key>] = [],
    limit: Int = 2000,
    start: @escaping @MainActor () async throws -> Run
) async throws -> ReplayReport {
    typealias Node = ReplayNode<Run.Key>
    func replay(_ path: [String]) async throws -> Node {
        let run = try await start()
        for move in path {
            await run.apply(move)
        }
        let node = Node(path: path, key: run.key, moves: run.moves)
        await run.finish()
        return node
    }

    var report = ReplayReport()
    defer {
        print(
            "WALK \(label) | \(report.rule ?? "\(rules.count) rules") | nodes \(report.nodes) depth \(report.depth)",
            "complete \(report.isComplete) missed \(report.missed)",
            "repeated \(report.repeated)/5 | \(report.trace ?? [])"
        )
    }
    var open = goals
    var level = try await [replay([])]
    var seen: Set<Run.Key> = [level[0].key]
    while !level.isEmpty {
        let paths = level.flatMap { node in node.moves.map { node.path + [$0] } }
        level = []
        for first in stride(from: 0, to: paths.count, by: 100) {
            let replays = paths[first ..< min(first + 100, paths.count)].map { path in
                Task { @MainActor in try await replay(path) }
            }
            for task in replays {
                let node = try await task.value
                guard report.trace == nil, seen.insert(node.key).inserted else { continue }
                report.nodes += 1
                report.depth = node.path.count
                open.removeAll { $0.holds(node.key) }
                report.missed = open.map(\.name)
                if let broken = rules.first(where: { !$0.holds(node.key) }) {
                    report.rule = broken.name
                    report.trace = node.path
                } else {
                    level.append(node)
                }
            }
            if let trace = report.trace, let rule = rules.first(where: { $0.name == report.rule }) {
                for length in 1 ... trace.count {
                    let key = try await replay(Array(trace.prefix(length))).key
                    print("STEP \(label) | \(rule.name) | \(trace[length - 1]) -> \(key)")
                }
                for _ in 0 ..< 5 where try await !rule.holds(replay(trace).key) {
                    report.repeated += 1
                }
                return report
            }
            guard report.nodes < limit else { return report }
        }
    }
    report.isComplete = true
    return report
}
