import AppKit

/// Runs a command-line program without blocking the UI.
enum Shell {
    struct Result {
        let status: Int32
        let out: String
        let err: String
        var succeeded: Bool { status == 0 }
    }

    enum Timeout: Equatable {
        case seconds(TimeInterval)
        /// For work whose length follows the user's file or that waits for the person; quitting the app cancels it too.
        case untilCancelled

        /// Never stopped, by a timer, a cancel or quitting: for a write that could damage what it writes if cut off halfway.
        case untilFinished

        static let quick = Timeout.seconds(30)
        /// Mounting and ejecting a disk image can take a while on a busy disk; neither is harmed by being stopped.
        static let diskImage = Timeout.seconds(300)
    }

    enum ShellError: LocalizedError, Equatable {
        case launchFailed(String)
        case timedOut(String, TimeInterval)

        var errorDescription: String? {
            switch self {
            case .launchFailed(let path): "Could not start \(Shell.name(path))."
            case .timedOut(let path, let seconds): "\(Shell.name(path)) did not finish within \(Self.wording(of: seconds)), so it was stopped."
            }
        }

        static func wording(of seconds: TimeInterval) -> String {
            let amount = seconds.formatted(.number.precision(.fractionLength(0...1)))
            return amount == 1.formatted() ? "1 second" : "\(amount) seconds"
        }
    }

    static let secondsFromTerminateToKill: TimeInterval = 2

    static var livePIDs: [Int32] { children.all().compactMap(\.pid) }
    static var stoppedProgramsAwaitingTheirKill: Int { stragglers.all().count }

    /// Cancelling the calling task stops the program, and the call then throws `CancellationError`.
    static func run(_ path: String, _ arguments: [String] = [], input: Data? = nil, timeout: Timeout,
                    onOutput: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        let out = Pipe(), err = Pipe()
        let inputPipe = input.map { _ in Pipe() }
        let streams = ProcessGroup.Streams(input: inputPipe?.fileHandleForReading, output: out.fileHandleForWriting, error: err.fileHandleForWriting)
        let program = RunningProgram(path: path, endsWithApp: timeout == .untilCancelled)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Result, Error>) in
                let text = UTF8Chunks()
                let outDrain = PipeDrain(out.fileHandleForReading) { chunk in onOutput?(text.decode(chunk)) }
                let errDrain = PipeDrain(err.fileHandleForReading)
                do {
                    try program.launch(arguments, streams) { stopped, status in
                        // A stopped program's children can keep the pipes open, so its output is not waited for.
                        if let stopped { return continuation.resume(throwing: stopError(stopped, path: path)) }
                        outDrain.waitUntilEmptied()
                        errDrain.waitUntilEmptied()
                        continuation.resume(returning: Result(status: status, out: outDrain.string, err: errDrain.string))
                    }
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                // The pipes reach their end only when every writer has closed them, and this app's copies are writers too.
                [streams.input, streams.output, streams.error].forEach { try? $0?.close() }
                outDrain.start()
                errDrain.start()
                if let inputPipe, let input {
                    try? inputPipe.fileHandleForWriting.write(contentsOf: input)
                    try? inputPipe.fileHandleForWriting.close()
                }
                if case .seconds(let seconds) = timeout { program.requestStop(.timedOut(seconds), after: seconds) }
            }
        } onCancel: { if timeout != .untilFinished { program.requestStop(.cancelled) } }
    }

    /// Blocks for at most `grace`: the app is gone once quitting returns, so nothing scheduled for later would run.
    static func stopChildrenBeforeQuit(grace: TimeInterval = secondsFromTerminateToKill) {
        let stopping = { children.all().filter(\.endsWithApp) + stragglers.all() }
        stopping().forEach { $0.requestStop(.cancelled) }
        let deadline = Date().addingTimeInterval(grace)
        while !stopping().allSatisfy(\.isQuiet), Date() < deadline { usleep(exitPollMicroseconds) }
        stopping().forEach { $0.killIfStillRunning() }
    }

    private static let exitPollMicroseconds: UInt32 = 10_000
    private static let children = ChildRegistry(watchesQuit: true)
    private static let stragglers = ChildRegistry(watchesQuit: false)

    private static func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }

    private static func stopError(_ reason: RunningProgram.Stop, path: String) -> Error {
        switch reason {
        case .cancelled:
            return CancellationError()
        case .timedOut(let seconds):
            let error = ShellError.timedOut(path, seconds)
            Log.warning("Program timed out", category: "shell", Log.details(error, ["program": name(path)]))
            return error
        }
    }

    private final class RunningProgram: @unchecked Sendable {
        enum Stop { case cancelled, timedOut(TimeInterval) }

        let endsWithApp: Bool
        private let path: String
        private let lock = NSLock()
        private var group: ProcessGroup?
        private var leaderExited = false
        private var reaped = false
        private var killed = false
        private var stopReason: Stop?
        private var timers: [DispatchWorkItem] = []

        var pid: Int32? {
            lock.lock(); defer { lock.unlock() }
            return group?.leader
        }

        init(path: String, endsWithApp: Bool) {
            self.path = path
            self.endsWithApp = endsWithApp
        }

        /// Holds the lock while the program starts, so a stop request lands either before the launch (which then never happens) or after it (and signals the program).
        func launch(_ arguments: [String], _ streams: ProcessGroup.Streams, onExit: @escaping @Sendable (Stop?, Int32) -> Void) throws {
            lock.lock(); defer { lock.unlock() }
            if stopReason != nil { throw CancellationError() }
            guard let group = ProcessGroup.start(path, arguments, streams) else { throw ShellError.launchFailed(path) }
            self.group = group
            Shell.children.add(self)
            Thread.detachNewThread { [self] in
                group.waitForLeaderToExit()
                let (stopped, status) = leaderHasExited(group)
                onExit(stopped, status)
            }
        }

        func requestStop(_ reason: Stop) {
            lock.lock(); defer { lock.unlock() }
            guard stopReason == nil, !leaderExited else { return }
            stopReason = reason
            guard let group else { return }
            group.signal(SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + Shell.secondsFromTerminateToKill) { [self] in killIfStillRunning() }
        }

        func requestStop(_ reason: Stop, after seconds: TimeInterval) {
            lock.lock(); defer { lock.unlock() }
            schedule(after: seconds) { [self] in requestStop(reason) }
        }

        var isQuiet: Bool {
            lock.lock(); defer { lock.unlock() }
            guard let group else { return true }
            return leaderExited && (reaped || !group.hasLivingMembers)
        }

        func killIfStillRunning() {
            lock.lock(); defer { lock.unlock() }
            guard let group, stopReason != nil, !reaped else { return }
            killed = true
            killEveryMember(of: group)
            if leaderExited { reap(group) }
        }

        /// A program that ended by itself is never signalled, so the helpers it meant to leave behind keep running.
        private func leaderHasExited(_ group: ProcessGroup) -> (Stop?, Int32) {
            lock.lock(); defer { lock.unlock() }
            leaderExited = true
            timers.forEach { $0.cancel() }
            timers = []
            var status: Int32 = 0
            if killed { killEveryMember(of: group) }
            if stopReason != nil, !killed, group.hasLivingMembers {
                // Joins the second list before leaving the first, so a quit that reads one and then the other always finds it.
                Shell.stragglers.add(self)
            } else {
                status = reap(group)
            }
            Shell.children.remove(self)
            return (stopReason, status)
        }

        /// Repeated, because a member that was starting a process when the signal arrived can leave that process behind.
        private func killEveryMember(of group: ProcessGroup) {
            for _ in 0..<Self.killPasses {
                group.signal(SIGKILL)
                if !group.hasLivingMembers { return }
                usleep(Self.microsecondsBetweenKillPasses)
            }
            Log.warning("Stopped program left processes running", category: "shell", ["program": Shell.name(path)])
        }

        /// Only once nothing more will be signalled: the group's number is free for another process from here on.
        @discardableResult
        private func reap(_ group: ProcessGroup) -> Int32 {
            reaped = true
            Shell.stragglers.remove(self)
            return group.reap()
        }

        private static let killPasses = 100
        private static let microsecondsBetweenKillPasses: UInt32 = 2000

        private func schedule(after seconds: TimeInterval, _ work: @escaping () -> Void) {
            guard !leaderExited else { return }
            let timer = DispatchWorkItem(block: work)
            timers.append(timer)
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timer)
        }
    }

    private final class ChildRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var live: [ObjectIdentifier: RunningProgram] = [:]
        private let watchesQuit: Bool
        private var quitObserver: NSObjectProtocol?

        init(watchesQuit: Bool) { self.watchesQuit = watchesQuit }

        func add(_ child: RunningProgram) {
            lock.lock(); defer { lock.unlock() }
            live[ObjectIdentifier(child)] = child
            guard watchesQuit else { return }
            quitObserver = quitObserver ?? NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in Shell.stopChildrenBeforeQuit() }
        }

        func remove(_ child: RunningProgram) {
            lock.lock(); defer { lock.unlock() }
            live[ObjectIdentifier(child)] = nil
        }

        func all() -> [RunningProgram] {
            lock.lock(); defer { lock.unlock() }
            return Array(live.values)
        }
    }

    /// Output arrives in arbitrary pieces, so a character can be cut in two; the cut-off bytes wait for the next piece.
    private final class UTF8Chunks: @unchecked Sendable {
        private static let longestCharacter = 4
        private let lock = NSLock()
        private var pending = Data()

        func decode(_ chunk: Data) -> String {
            lock.lock(); defer { lock.unlock() }
            pending.append(chunk)
            for held in 0..<min(Self.longestCharacter, pending.count + 1) {
                guard let text = String(bytes: pending.dropLast(held), encoding: .utf8) else { continue }
                pending = Data(pending.suffix(held))
                return text
            }
            defer { pending = Data() }
            return String(decoding: pending, as: UTF8.self)
        }
    }

    /// Reads a pipe to its end on one thread of its own, so the pieces stay in order and none is left behind when the program exits.
    private final class PipeDrain: @unchecked Sendable {
        private static let secondsToWaitAfterExit: TimeInterval = 5
        private let handle: FileHandle
        private let onChunk: (@Sendable (Data) -> Void)?
        private let emptied = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var data = Data()

        init(_ handle: FileHandle, onChunk: (@Sendable (Data) -> Void)? = nil) {
            self.handle = handle
            self.onChunk = onChunk
        }

        func start() {
            Thread.detachNewThread { [self] in
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    lock.lock(); data.append(chunk); lock.unlock()
                    onChunk?(chunk)
                }
                emptied.signal()
            }
        }

        /// Bounded, because a child the program left running can hold the pipe open after the program itself has exited.
        func waitUntilEmptied() {
            _ = emptied.wait(timeout: .now() + Self.secondsToWaitAfterExit)
        }

        var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
    }
}
