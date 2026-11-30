import XCTest
@testable import Toolbox

@MainActor
final class VaultComparisonTests: XCTestCase {
    private func item(_ name: String) -> VaultItem {
        VaultItem(url: URL(fileURLWithPath: "/compare/\(name)"), kind: .image, added: .distantPast, bytes: 4)
    }

    private func group(vault: [String], incoming: [String], match: VaultDuplicates.Match = .exact) -> VaultComparison.Group {
        VaultComparison.Group(copies: vault.map { .init(item: item($0), place: .vault) } + incoming.map { .init(item: item($0), place: .incoming) },
                              match: match)
    }

    private func comparison() -> VaultComparison {
        VaultComparison(origin: .adding) { $0.url }
    }

    func testNothingIsTickedAndNothingCanBeConfirmedUntilACopyIsTicked() async throws {
        let review = comparison()
        let shown = group(vault: ["a.png"], incoming: ["b.png"])
        let choice = Task { await review.choose(shown, number: 1, of: 1) }
        try await waitUntil("the set is shown") { review.group != nil }

        XCTAssertTrue(review.ticked.isEmpty)
        XCTAssertFalse(review.canConfirm)
        review.confirm()
        review.toggleFocused()
        XCTAssertTrue(review.canConfirm)
        review.confirm()

        let decision = await choice.value
        XCTAssertEqual(decision, .keep([item("a.png").id]))
        review.end()
    }

    func testTheExactChoiceIsRepeatedForLaterExactSetsOnlyWhenAsked() async throws {
        let review = comparison()
        let first = group(vault: ["a.png"], incoming: ["a copy.png"])
        let choice = Task { await review.choose(first, number: 1, of: 3) }
        try await waitUntil("the set is shown") { review.group != nil }
        review.toggle(item("a.png").id)
        XCTAssertNil(review.whyNoRepeat)
        review.repeatsExactChoice = true
        review.confirm()
        _ = await choice.value

        let later = await review.choose(group(vault: ["b.png"], incoming: ["b copy.png"]), number: 2, of: 3)
        XCTAssertEqual(later, .keep([item("b.png").id]), "the vault copy was not kept without asking")

        let likely = Task { await review.choose(group(vault: ["c.png"], incoming: ["c 2.png"], match: .likely), number: 3, of: 3) }
        try await waitUntil("a likely set is still shown") { review.group?.match == .likely }
        review.cancel()
        let stopped = await likely.value
        XCTAssertEqual(stopped, .stop)
        review.end()
    }

    func testAChoiceThatIsNotOneSideCannotBeRepeated() async throws {
        let review = comparison()
        let shown = group(vault: ["a.png", "b.png"], incoming: ["c.png"])
        let choice = Task { await review.choose(shown, number: 1, of: 2) }
        try await waitUntil("the set is shown") { review.group != nil }

        review.toggle(item("a.png").id)
        review.toggle(item("c.png").id)

        XCTAssertNotNil(review.whyNoRepeat)
        review.cancel()
        _ = await choice.value
        review.end()
    }

    func testAReviewWhoseTaskIsCancelledStopsWithoutAnAnswer() async throws {
        let review = comparison()
        let choice = Task { await review.choose(group(vault: ["a.png"], incoming: ["b.png"]), number: 1, of: 1) }
        try await waitUntil("the set is shown") { review.group != nil }

        choice.cancel()

        let stopped = await choice.value
        XCTAssertEqual(stopped, .stop)
        review.end()
    }

    func testCancelAfterAConfirmedKeepStillReturnsTheKeep() async throws {
        let review = comparison()
        let shown = group(vault: ["a.png"], incoming: ["b.png"])
        let choice = Task { await review.choose(shown, number: 1, of: 2) }
        try await waitUntil("the set is shown") { review.group != nil }

        review.toggle(item("a.png").id)
        review.confirm()
        review.cancel()

        let decision = await choice.value
        XCTAssertEqual(decision, .keep([item("a.png").id]), "Cancel dropped a keep that was already confirmed")
        let later = await review.choose(group(vault: ["c.png"], incoming: ["d.png"]), number: 2, of: 2)
        XCTAssertEqual(later, .stop, "Cancel did not stop the sets after it")
        review.end()
    }

    func testKeepAllTicksEveryCopy() async throws {
        let review = comparison()
        let shown = group(vault: ["a.png", "b.png"], incoming: ["c.png"])
        let choice = Task { await review.choose(shown, number: 1, of: 1) }
        try await waitUntil("the set is shown") { review.group != nil }

        review.keepAll()
        review.confirm()

        let kept = await choice.value
        XCTAssertEqual(kept, .keep(Set(shown.copies.map(\.id))))
        review.end()
    }

    func testConfirmingAgainWhileCarryingOutLeavesTheExactPatternUnchanged() async throws {
        let review = comparison()
        let first = group(vault: ["a.png"], incoming: ["a copy.png"])
        let choice = Task { await review.choose(first, number: 1, of: 2) }
        try await waitUntil("the set is shown") { review.group != nil }
        review.toggle(item("a.png").id)
        review.repeatsExactChoice = true
        review.confirm()
        _ = await choice.value

        XCTAssertTrue(review.isCarryingOut)
        XCTAssertFalse(review.canConfirm)
        review.toggle(item("a.png").id)
        review.toggle(item("a copy.png").id)
        review.keepAll()
        review.confirm()

        XCTAssertEqual(review.lastExactPattern, .keepVaultOnly, "a stale confirmation flipped the pattern")
        let next = await review.choose(group(vault: ["b.png"], incoming: ["b copy.png"]), number: 2, of: 2)
        XCTAssertEqual(next, .keep([item("b.png").id]))
        review.end()
    }

    func testCancellingBetweenRepeatedExactSetsStopsTheNextChoice() async throws {
        let review = comparison()
        let first = group(vault: ["a.png"], incoming: ["a copy.png"])
        let choice = Task { await review.choose(first, number: 1, of: 3) }
        try await waitUntil("the set is shown") { review.group != nil }
        review.toggle(item("a.png").id)
        review.repeatsExactChoice = true
        review.confirm()
        _ = await choice.value

        review.cancel()
        let next = await review.choose(group(vault: ["b.png"], incoming: ["b copy.png"]), number: 2, of: 3)

        XCTAssertEqual(next, .stop, "Cancel between two repeated exact sets was lost")
        review.end()
    }

    func testEndingTheComparisonCancelsAnInFlightPlayableLoad() async throws {
        let started = Locked(false)
        let sawCancel = Locked(false)
        let pending = Locked<CheckedContinuation<Void, Never>?>(nil)
        let review = VaultComparison(origin: .vault) { item in
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    var alreadyCancelled = false
                    pending.update { slot in
                        started.set(true)
                        if sawCancel.value {
                            alreadyCancelled = true
                        } else {
                            slot = continuation
                        }
                    }
                    if alreadyCancelled { continuation.resume() }
                }
            } onCancel: {
                var waiting: CheckedContinuation<Void, Never>?
                pending.update { slot in
                    sawCancel.set(true)
                    waiting = slot
                    slot = nil
                }
                waiting?.resume()
            }
            return item.url
        }
        let shown = group(vault: ["a.png", "b.png"], incoming: [])
        let choice = Task { await review.choose(shown, number: 1, of: 1) }
        try await waitUntil("playable load started") { started.value }

        review.end()
        await review.waitForLoad()
        let decision = await choice.value

        XCTAssertEqual(decision, .stop)
        XCTAssertTrue(sawCancel.value, "ending the comparison did not cancel the background load")
    }

    func testAShorterVideoCanBeReplayedAloneAfterReachingItsEnd() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-playback-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let short = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("short.mp4"), scene: .stripes,
                                                        seconds: 1, width: 160, height: 160, bitrate: 300_000)
        let long = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("long.mp4"), scene: .stripes,
                                                       seconds: 3, width: 160, height: 160, bitrate: 300_000)
        let playback = VaultSyncedPlayback()
        defer { playback.release() }
        playback.load([short, long])
        try await waitUntil(timeout: .seconds(10), "lengths loaded") { playback.length >= 2.5 }

        await playback.play(only: 0)
        try await waitUntil(timeout: .seconds(10), "short copy reached its end") { !playback.isPlaying && playback.position > 0.5 }

        playback.togglePlay(only: 0)
        try await waitUntil(timeout: .seconds(10), "short copy rewound and started playing") { playback.isPlaying && playback.position < 0.5 }
        try await pause(for: .milliseconds(250), because: "solo replay must stay playing past the first periodic observer tick")

        XCTAssertTrue(playback.isPlaying, "short copy stopped immediately instead of replaying from the start")
    }

    func testPlayAllRightAfterLoadingFollowsTheLongestCopy() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-playback-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let short = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("short.mp4"), scene: .stripes,
                                                        seconds: 1, width: 160, height: 160, bitrate: 300_000)
        let long = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("long.mp4"), scene: .stripes,
                                                       seconds: 3, width: 160, height: 160, bitrate: 300_000)
        let playback = VaultSyncedPlayback()
        defer { playback.release() }
        playback.load([short, long])

        await playback.play(only: nil)

        XCTAssertTrue(playback.isReady)
        XCTAssertGreaterThanOrEqual(playback.length, 2.5, "Play All started before the lengths were known")
        try await waitUntil(timeout: .seconds(10), "Play All went past the short copy's end") { playback.position > 1.5 }
        XCTAssertTrue(playback.isPlaying, "Play All stopped at the short first copy's end")
    }

    func testAPauseRightAfterTwoPlaysLeavesEveryCopyStopped() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-playback-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("first.mp4"), scene: .stripes,
                                                        seconds: 3, width: 160, height: 160, bitrate: 300_000)
        let second = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("second.mp4"), scene: .stripes,
                                                         seconds: 3, width: 160, height: 160, bitrate: 300_000)
        let playback = VaultSyncedPlayback()
        defer { playback.release() }
        playback.load([first, second])
        try await waitUntil(timeout: .seconds(10), "lengths loaded") { playback.isReady }

        playback.togglePlay(only: 0)
        playback.togglePlayAll()
        playback.pause()
        try await pause(for: .milliseconds(800), because: "a play still waiting on its seek would have started a copy by now")

        XCTAssertFalse(playback.isPlaying)
        XCTAssertTrue(playback.players.allSatisfy { $0.rate == 0 }, "a copy kept playing after the pause")
    }

    func testScrubbingRightAfterPlayKeepsPlayingFromTheNewTime() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-playback-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("first.mp4"), scene: .stripes,
                                                        seconds: 3, width: 160, height: 160, bitrate: 300_000)
        let second = try await VaultTestMedia.sceneVideo(at: dir.appendingPathComponent("second.mp4"), scene: .stripes,
                                                         seconds: 3, width: 160, height: 160, bitrate: 300_000)
        let playback = VaultSyncedPlayback()
        defer { playback.release() }
        playback.load([first, second])
        try await waitUntil(timeout: .seconds(10), "lengths loaded") { playback.isReady }

        playback.togglePlayAll()
        await playback.seek(to: 1)

        try await waitUntil(timeout: .seconds(10), "playback resumed after the scrub") { playback.isPlaying && playback.position > 1.2 }
    }
}
