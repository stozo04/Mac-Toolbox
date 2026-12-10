import AppKit

@MainActor
final class QuitPreparation {
    static let shared = QuitPreparation()
    private var steps: [Step] = []
    private var cleanups: [Cleanup] = []

    private struct Step {
        let patience: Duration
        let mayQuitUnfinished: @MainActor () -> Bool
        let begin: @MainActor () -> Task<Bool, Never>?
    }

    private struct Cleanup {
        let patience: Duration
        let onTimeout: @MainActor () -> Void
        let begin: @MainActor () -> Task<Void, Never>?
    }

    func add(patience: Duration, mayQuitUnfinished: @escaping @MainActor () -> Bool = { true },
             _ step: @escaping @MainActor () -> Task<Bool, Never>?) {
        steps.append(Step(patience: patience, mayQuitUnfinished: mayQuitUnfinished, begin: step))
    }

    /// Runs only after every step above has agreed to quit, so a refused quit never cancels this work.
    func addCleanup(patience: Duration, onTimeout: @escaping @MainActor () -> Void = {},
                    _ cleanup: @escaping @MainActor () -> Task<Void, Never>?) {
        cleanups.append(Cleanup(patience: patience, onTimeout: onTimeout, begin: cleanup))
    }

    func terminateReply(reply: @escaping @MainActor (_ mayQuit: Bool) -> Void) -> NSApplication.TerminateReply {
        let begun = steps.compactMap { step in step.begin().map { (work: $0, step: step) } }
        if let patience = begun.map(\.step.patience).max() {
            Task {
                let mayQuit: Bool
                if await Self.finished(begun.map(\.work), within: patience) {
                    var agreed = true
                    for (work, _) in begun where await !work.value { agreed = false }
                    mayQuit = agreed
                } else {
                    Log.warning("Quit preparations did not finish", category: "app", ["waited": "\(patience)"])
                    mayQuit = begun.map { $0.step.mayQuitUnfinished() }.allSatisfy { $0 }
                }
                guard mayQuit else { return reply(false) }
                await runCleanups()
                reply(true)
            }
            return .terminateLater
        }
        let cleanupBegun = beginCleanups()
        guard let patience = cleanupBegun.map(\.cleanup.patience).max() else { return .terminateNow }
        Task {
            await finishCleanups(cleanupBegun, within: patience)
            reply(true)
        }
        return .terminateLater
    }

    private func beginCleanups() -> [(work: Task<Void, Never>, cleanup: Cleanup)] {
        cleanups.compactMap { cleanup in cleanup.begin().map { (work: $0, cleanup: cleanup) } }
    }

    private func runCleanups() async {
        let begun = beginCleanups()
        guard let patience = begun.map(\.cleanup.patience).max() else { return }
        await finishCleanups(begun, within: patience)
    }

    private func finishCleanups(_ begun: [(work: Task<Void, Never>, cleanup: Cleanup)], within patience: Duration) async {
        guard !(await Self.finished(begun.map(\.work), within: patience)) else { return }
        Log.warning("Quit cleanups did not finish", category: "app", ["waited": "\(patience)"])
        for (_, cleanup) in begun { cleanup.onTimeout() }
    }

    static func finished<Answer: Sendable>(_ work: [Task<Answer, Never>], within patience: Duration) async -> Bool {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            Task {
                for task in work { _ = await task.value }
                answer.give(true)
            }
            Task {
                try? await Task.sleep(for: patience)
                answer.give(false)
            }
        }
    }

    private final class FirstAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?

        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

        func give(_ answer: Bool) {
            let waiting = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: answer)
        }
    }
}
