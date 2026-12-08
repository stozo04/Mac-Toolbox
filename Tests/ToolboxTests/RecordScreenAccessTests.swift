import XCTest
@testable import Toolbox

@MainActor
final class RecordScreenAccessTests: XCTestCase {
    private final class Requests { var count = 0 }

    private struct Refused: LocalizedError {
        var errorDescription: String? { "The user declined TCCs for application, window, display capture" }
    }

    private func access(preflight: Bool, requests: Requests = Requests(),
                        load: @escaping @MainActor () async throws -> CaptureSources.Listing) -> ScreenCaptureAccess {
        ScreenCaptureAccess(preflight: { preflight }, request: { requests.count += 1 }, loadSources: load)
    }

    func testARefusalIsLoggedWithTheErrorAndWhatPreflightSaid() async throws {
        let sink = MemorySink(minimumLevel: .warning)
        Log.configure(sinks: [sink])
        defer { Log.configure(sinks: []) }
        let model = RecordScreenModel(screenAccess: access(preflight: true) { throw Refused() })

        await model.refresh()

        XCTAssertEqual(model.access, .denied)
        let event = try XCTUnwrap(sink.events.first)
        XCTAssertEqual(event.level, .warning)
        XCTAssertEqual(event.category, "record")
        XCTAssertEqual(event.metadata["preflight_allowed"], "true")
        XCTAssertEqual(event.metadata["error_description"], "The user declined TCCs for application, window, display capture")
    }

    func testAllowedAccessLogsNothing() async {
        let sink = MemorySink(minimumLevel: .warning)
        Log.configure(sinks: [sink])
        defer { Log.configure(sinks: []) }
        let model = RecordScreenModel(screenAccess: access(preflight: true) { CaptureSources.Listing(displays: [], windows: []) })

        await model.refresh()

        XCTAssertEqual(model.access, .allowed)
        XCTAssertTrue(sink.events.isEmpty)
    }

    func testAsksMacOSOnlyOnTheFirstLookWithoutPermission() async {
        let requests = Requests()
        let model = RecordScreenModel(screenAccess: access(preflight: false, requests: requests) { throw Refused() })

        await model.refresh()
        await model.refresh()

        XCTAssertEqual(requests.count, 1)
    }

    func testRefreshOnActivateReloadsOnlyWhenAllowed() async {
        let loads = Requests()
        var shouldFail = false
        let model = RecordScreenModel(screenAccess: access(preflight: true) {
            loads.count += 1
            if shouldFail { throw Refused() }
            return CaptureSources.Listing(displays: [], windows: [])
        })

        // Before initial refresh (access is unknown): skipped.
        await model.refreshOnActivate()
        XCTAssertEqual(loads.count, 0)

        // Once allowed: reloads whenever Toolbox returns to the front.
        await model.refresh()
        XCTAssertEqual(loads.count, 1)
        await model.refreshOnActivate()
        XCTAssertEqual(loads.count, 2)

        // When denied: does not keep retrying and logging on every focus change.
        shouldFail = true
        await model.refresh()
        XCTAssertEqual(model.access, .denied)
        XCTAssertEqual(loads.count, 3)
        await model.refreshOnActivate()
        XCTAssertEqual(loads.count, 3)
    }

    func testRefreshCoalescesFollowUpRequestedWhileLoading() async throws {
        let loads = Requests()
        var gate: CheckedContinuation<Void, Never>?
        let model = RecordScreenModel(screenAccess: access(preflight: true) {
            loads.count += 1
            if loads.count == 1 {
                await withCheckedContinuation { continuation in
                    gate = continuation
                }
            }
            return CaptureSources.Listing(displays: [], windows: [])
        })

        let first = Task { await model.refresh() }
        try await waitUntil("first refresh starts loading") { gate != nil }

        // Multiple refreshes requested while in flight coalesce into one follow-up load.
        await model.refresh()
        await model.refresh()
        XCTAssertEqual(loads.count, 1)

        gate?.resume()
        await first.value

        XCTAssertEqual(loads.count, 2)
        XCTAssertFalse(model.isLoading)
    }
}
