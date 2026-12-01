import XCTest
@testable import Toolbox

final class ShellTests: XCTestCase {
    private static let ignoresSIGTERM = "trap '' TERM; echo $$; exec /bin/sleep 20"
    private static let printsItsPID = "echo $$; exec /bin/sleep 20"
    private static let leavesAChild = "/bin/sleep 20 & echo $!; wait"
    private static let leavesAChildThatIgnoresSIGTERM = #"/bin/sh -c 'trap "" TERM; echo $$; exec /bin/sleep 20' & wait"#
    private static let leavesAGrandchild = "/bin/sh -c '/bin/sleep 20 & echo $!; wait' & wait"
    private static let leavesAnOrphan = "/bin/sh -c '/bin/sleep 20 & echo $!'; exec /bin/sleep 20"
    private static let endsLeavingAHelper = "/bin/sleep 20 > /dev/null 2>&1 & echo $!"
    private static let startsAChildWhenToldToStop = "trap '/bin/sleep 20 & echo $!' TERM; echo started; while true; do /bin/sleep 0.1; done"
    private static let ignoresSIGTERMAndSoDoesItsChild = #"trap "" TERM; /bin/sh -c 'echo $$; exec /bin/sleep 20' & wait"#

    override func tearDown() { killProgramsLeftRunning() }

    private func spin(microseconds: Int) {
        let end = DispatchTime.now().uptimeNanoseconds + UInt64(microseconds) * 1000
        while DispatchTime.now().uptimeNanoseconds < end {}
    }

    private func start(_ script: String, timeout: Shell.Timeout) async throws -> (run: Task<Shell.Result, Error>, pid: Int32) {
        let child = Locked<Int32?>(nil)
        killAfterTest(child)
        let run = Task.detached {
            try await Shell.run("/bin/sh", ["-c", script], timeout: timeout) { text in
                if let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) { child.set(pid) }
            }
        }
        try await waitUntil("the program has printed its process number") { child.value != nil }
        return (run, try XCTUnwrap(child.value))
    }

    private func assertCancelled(_ result: Result<Shell.Result, Error>, file: StaticString = #filePath, line: UInt = #line) {
        guard case .failure(let error) = result else { return XCTFail("the run returned a result instead of throwing", file: file, line: line) }
        XCTAssertTrue(error is CancellationError, "threw \(error)", file: file, line: line)
    }

    // MARK: Cancelling

    func testATaskCancelledBeforeItStartsNeverRunsTheProgram() async {
        let started = Date()
        let run = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await Shell.run("/bin/sleep", ["5"], timeout: .untilCancelled)
        }
        assertCancelled(await run.result)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testCancellingJustAfterStartAlwaysStopsTheProgram() async {
        let attempts = 240
        let batch = 8
        let longestDelay = 3000
        var late: [Int] = []
        var notCancelled = 0
        for first in stride(from: 0, to: attempts, by: batch) {
            let outcomes = await withTaskGroup(of: (delay: Int, seconds: Double, cancelled: Bool).self) { group in
                for index in first..<min(first + batch, attempts) {
                    let delay = index * longestDelay / attempts
                    group.addTask { [spin] in
                        let run = Task.detached { try await Shell.run("/bin/sleep", ["5"], timeout: .untilCancelled) }
                        spin(delay)
                        let cancelled = Date()
                        run.cancel()
                        let result = await run.result
                        if case .failure(let error) = result { return (delay, Date().timeIntervalSince(cancelled), error is CancellationError) }
                        return (delay, Date().timeIntervalSince(cancelled), false)
                    }
                }
                var outcomes: [(delay: Int, seconds: Double, cancelled: Bool)] = []
                for await outcome in group { outcomes.append(outcome) }
                return outcomes
            }
            late += outcomes.filter { $0.seconds > 1 }.map(\.delay)
            notCancelled += outcomes.filter { !$0.cancelled }.count
        }
        XCTAssertTrue(late.isEmpty, "\(late.count) of \(attempts) cancelled runs kept going for more than 1 s after the cancel; cancel delays in microseconds: \(late.sorted())")
        XCTAssertEqual(notCancelled, 0, "cancelled runs that did not throw CancellationError")
    }

    func testCancellingAProgramThatIgnoresSIGTERMKillsIt() async throws {
        let (run, pid) = try await start(Self.ignoresSIGTERM, timeout: .untilCancelled)
        let cancelled = Date()
        run.cancel()
        assertCancelled(await run.result)
        XCTAssertFalse(isRunning(pid))
        XCTAssertLessThan(Date().timeIntervalSince(cancelled), Shell.secondsFromTerminateToKill + 3)
    }

    // MARK: Timeouts

    func testATimeoutStopsAProgramThatIgnoresSIGTERM() async throws {
        let (run, pid) = try await start(Self.ignoresSIGTERM, timeout: .seconds(0.5))
        let result = await run.result
        guard case .failure(let error) = result else { return XCTFail("the run returned a result instead of timing out") }
        XCTAssertEqual(error as? Shell.ShellError, .timedOut("/bin/sh", 0.5))
        XCTAssertFalse(isRunning(pid))
    }

    func testATimeoutIsToldApartFromAProgramThatExitsWithTheSameStatus() async throws {
        let ordinary = try await Shell.run("/bin/sh", ["-c", "exit 15"], timeout: .quick)
        XCTAssertEqual(ordinary.status, SIGTERM)
        do {
            _ = try await Shell.run("/bin/sleep", ["20"], timeout: .seconds(1))
            XCTFail("a timed out sleep returned a result")
        } catch {
            XCTAssertEqual(error as? Shell.ShellError, .timedOut("/bin/sleep", 1))
            XCTAssertEqual(error.localizedDescription, "sleep did not finish within 1 second, so it was stopped.")
        }
    }

    func testATimeoutShorterThanASecondIsNotCalledZeroSeconds() {
        XCTAssertEqual(Shell.ShellError.timedOut("/usr/bin/hdiutil", 0.3).localizedDescription,
                       "hdiutil did not finish within 0.3 seconds, so it was stopped.")
        XCTAssertEqual(Shell.ShellError.wording(of: 30), "30 seconds")
        XCTAssertEqual(Shell.ShellError.wording(of: 2.5), "2.5 seconds")
    }

    func testAProgramThatEndsBeforeItsTimeoutReturnsItsResult() async throws {
        let result = try await Shell.run("/bin/echo", ["done"], timeout: .seconds(1))
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.out, "done\n")
    }

    // MARK: Quitting

    func testQuittingStopsOnlyTheProgramsThatRunUntilCancelled() async throws {
        let (polite, politePID) = try await start(Self.printsItsPID, timeout: .untilCancelled)
        let (stubborn, stubbornPID) = try await start(Self.ignoresSIGTERM, timeout: .untilCancelled)
        let (bounded, boundedPID) = try await start(Self.printsItsPID, timeout: .seconds(20))

        Shell.stopChildrenBeforeQuit(grace: 0.3)

        assertCancelled(await polite.result)
        assertCancelled(await stubborn.result)
        XCTAssertFalse(isRunning(politePID))
        XCTAssertFalse(isRunning(stubbornPID))
        XCTAssertTrue(isRunning(boundedPID), "a program with a timeout ends by itself and is left to finish")
        bounded.cancel()
        assertCancelled(await bounded.result)
    }

    func testAProgramThatRunsUntilFinishedIsNotStoppedByACancelOrByQuitting() async throws {
        let (write, pid) = try await start("echo $$; exec /bin/sleep 1.5", timeout: .untilFinished)

        write.cancel()
        Shell.stopChildrenBeforeQuit(grace: 0.2)

        XCTAssertTrue(isRunning(pid), "a write that must not be cut off halfway is left to finish")
        let result = try await write.value
        XCTAssertTrue(result.succeeded)
    }

    // MARK: Children

    func testCancellingStopsTheProgramsChildrenToo() async throws {
        let (run, child) = try await start(Self.leavesAChild, timeout: .untilCancelled)

        run.cancel()

        assertCancelled(await run.result)
        try await waitUntil("the child has stopped") { !isRunning(child) }
    }

    func testATimeoutStopsTheProgramsChildrenToo() async throws {
        let (run, child) = try await start(Self.leavesAChild, timeout: .seconds(0.5))

        let result = await run.result

        guard case .failure(let error) = result else { return XCTFail("the run returned a result instead of timing out") }
        XCTAssertEqual(error as? Shell.ShellError, .timedOut("/bin/sh", 0.5))
        try await waitUntil("the child has stopped") { !isRunning(child) }
    }

    func testAChildThatIgnoresSIGTERMIsKilledAfterTheGrace() async throws {
        let (run, child) = try await start(Self.leavesAChildThatIgnoresSIGTERM, timeout: .untilCancelled)
        let cancelled = Date()

        run.cancel()

        assertCancelled(await run.result)
        try await waitUntil("the child has been killed") { !isRunning(child) }
        XCTAssertLessThan(Date().timeIntervalSince(cancelled), Shell.secondsFromTerminateToKill + 3)
    }

    func testQuittingStopsTheProgramsChildrenToo() async throws {
        let (polite, politeChild) = try await start(Self.leavesAChild, timeout: .untilCancelled)
        let (stubborn, stubbornChild) = try await start(Self.leavesAChildThatIgnoresSIGTERM, timeout: .untilCancelled)

        Shell.stopChildrenBeforeQuit(grace: 0.3)

        assertCancelled(await polite.result)
        assertCancelled(await stubborn.result)
        try await waitUntil(timeout: .seconds(1), "the children are gone once quitting returns") {
            !isRunning(politeChild) && !isRunning(stubbornChild)
        }
    }

    func testQuittingKillsTheChildrenOfAProgramThatWasAlreadyStopped() async throws {
        let (run, child) = try await start(Self.leavesAChildThatIgnoresSIGTERM, timeout: .untilCancelled)
        run.cancel()
        assertCancelled(await run.result)
        XCTAssertTrue(isRunning(child), "the child ignores SIGTERM and waits for the kill after the grace")

        Shell.stopChildrenBeforeQuit(grace: 0.3)

        try await waitUntil(timeout: .seconds(1), "the child is gone once quitting returns, before the grace of the cancel ends") {
            !isRunning(child)
        }
    }

    func testAProgramKilledTogetherWithItsChildrenIsNotKeptForQuitting() async throws {
        let (run, child) = try await start(Self.ignoresSIGTERMAndSoDoesItsChild, timeout: .untilCancelled)

        run.cancel()

        assertCancelled(await run.result)
        try await waitUntil("the child has been killed") { !isRunning(child) }
        XCTAssertEqual(Shell.stoppedProgramsAwaitingTheirKill, 0)
    }

    func testAChildStartedAfterTheStopBeganIsKilledWithTheProgram() async throws {
        let started = Locked(false)
        let child = Locked<Int32?>(nil)
        killAfterTest(child)
        let run = Task.detached {
            try await Shell.run("/bin/sh", ["-c", Self.startsAChildWhenToldToStop], timeout: .untilCancelled) { text in
                for line in text.split(whereSeparator: \.isNewline) {
                    if line == "started" { started.set(true) }
                    if let pid = Int32(line) { child.set(pid) }
                }
            }
        }
        try await waitUntil("the program is running") { started.value }

        run.cancel()

        assertCancelled(await run.result)
        try await waitUntil("the program has started its late child") { child.value != nil }
        let late = try XCTUnwrap(child.value)
        try await waitUntil("the late child has been killed") { !isRunning(late) }
    }

    func testCancellingStopsAGrandchildToo() async throws {
        let (run, grandchild) = try await start(Self.leavesAGrandchild, timeout: .untilCancelled)

        run.cancel()

        assertCancelled(await run.result)
        try await waitUntil("the grandchild has stopped") { !isRunning(grandchild) }
    }

    func testCancellingStopsAHelperWhoseOwnParentHasAlreadyExited() async throws {
        let (run, orphan) = try await start(Self.leavesAnOrphan, timeout: .untilCancelled)

        run.cancel()

        assertCancelled(await run.result)
        try await waitUntil("the orphan has stopped") { !isRunning(orphan) }
    }

    func testAProgramThatEndsByItselfLeavesItsHelperRunning() async throws {
        let (run, helper) = try await start(Self.endsLeavingAHelper, timeout: .quick)

        let result = try await run.value

        XCTAssertTrue(result.succeeded)
        XCTAssertTrue(isRunning(helper), "only a stop reaches the helpers; a program that finished meant to leave them")
    }

    func testAProgramLeadsAProcessGroupOfItsOwn() async throws {
        let (run, pid) = try await start(Self.printsItsPID, timeout: .untilCancelled)

        XCTAssertEqual(getpgid(pid), pid)
        XCTAssertNotEqual(getpgid(pid), getpgrp())
        run.cancel()
        assertCancelled(await run.result)
    }

    // MARK: Starting

    func testAProgramThatDoesNotExistFailsToStart() async {
        do {
            _ = try await Shell.run("/nonexistent/program", timeout: .quick)
            XCTFail("a missing program returned a result")
        } catch {
            XCTAssertEqual(error as? Shell.ShellError, .launchFailed("/nonexistent/program"))
        }
        XCTAssertEqual(Shell.livePIDs, [])
    }

    func testAProgramGetsItsArgumentsItsInputAndTheEnvironment() async throws {
        let home = try XCTUnwrap(ProcessInfo.processInfo.environment["HOME"])

        let result = try await Shell.run("/bin/sh", ["-c", #"cat; printf '|%s|%s|%s' "$1" "$2" "$HOME""#, "sh", "two words", "ünï"],
                                         input: Data("typed in".utf8), timeout: .quick)

        XCTAssertEqual(result.out, "typed in|two words|ünï|\(home)")
    }

    func testAProgramWithNoInputReadsNothing() async throws {
        let result = try await Shell.run("/bin/cat", timeout: .quick)

        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.out, "")
    }

    func testStandardErrorAndTheExitStatusAreReturned() async throws {
        let result = try await Shell.run("/bin/sh", ["-c", "echo oops >&2; exit 3"], timeout: .quick)

        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.err, "oops\n")
    }

    func testAProgramEndedByASignalReportsTheSignal() async throws {
        let result = try await Shell.run("/bin/sh", ["-c", "kill -KILL $$"], timeout: .quick)

        XCTAssertEqual(result.status, SIGKILL)
    }

    func testAProgramDoesNotInheritThisAppsOpenFiles() async throws {
        let descriptor: Int32 = 200
        XCTAssertEqual(dup2(STDERR_FILENO, descriptor), descriptor)
        defer { close(descriptor) }

        let result = try await Shell.run("/bin/sh", ["-c", "(: <&\(descriptor)) 2> /dev/null && echo inherited || echo closed"], timeout: .quick)

        XCTAssertEqual(result.out, "closed\n")
    }

    // MARK: Output

    func testAllOutputOfAFinishedProgramIsReturned() async throws {
        let runs = 300
        let batch = 12
        let expected = (1...200_000).map(String.init).joined(separator: "\n") + "\n"
        var wrong = 0
        for first in stride(from: 0, to: runs, by: batch) {
            wrong += await withTaskGroup(of: String?.self) { group in
                for _ in first..<min(first + batch, runs) {
                    group.addTask { try? await Shell.run("/usr/bin/seq", ["1", "200000"], timeout: .quick).out }
                }
                var wrong = 0
                for await output in group where output != expected { wrong += 1 }
                return wrong
            }
        }
        XCTAssertEqual(wrong, 0, "outputs that were cut short, reordered or missing in \(runs) runs")
    }

    func testStreamedOutputIsCompleteAndNeverCutsACharacterInTwo() async throws {
        let pieces = Locked<[String]>([])
        let result = try await Shell.run("/bin/sh", ["-c", #"printf 'caf\303'; sleep 0.2; printf '\251\n'; printf 'end'"#], timeout: .quick) { piece in
            pieces.update { $0.append(piece) }
        }
        XCTAssertEqual(result.out, "café\nend")
        XCTAssertEqual(pieces.value.joined(), result.out)
        XCTAssertFalse(pieces.value.contains { $0.contains("\u{FFFD}") }, "\(pieces.value)")
    }
}
