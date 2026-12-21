import Foundation

// Owned by the window worker. Only a confirmed change replaces Undo.
struct WindowArrangements<ID: Equatable> {
    struct Entry {
        let target: ID
        let original, previous, confirmed: CGRect
        let screens: WindowScreens
    }
    private var saved: [Entry] = []
    private var interrupted: [(ID, CGRect)] = []
    private(set) var undo: ID?
    mutating func clearUndo() { undo = nil }

    mutating func failedUndo(_ failure: WindowActionFailure) {
        guard let undo, failure == .changed || failure == .unavailable else { return }
        discard(undo)
    }

    mutating func discard(_ id: ID) {
        saved.removeAll { $0.target == id }
        if undo == id { undo = nil }
    }

    mutating func stop(_ id: ID, before: CGRect) {
        discard(id)
        interrupted.append((id, before))
    }

    mutating func confirm(_ id: ID, original: CGRect, actual: CGRect, screens: WindowScreens) {
        let prior = saved.first { $0.target == id && WindowScreens.same($0.confirmed, original) && $0.screens == screens }
        discard(id)
        saved.append(Entry(target: id, original: prior?.original ?? original, previous: original,
                           confirmed: actual, screens: screens))
        undo = id
    }

    mutating func didUndo(_ id: ID, actual: CGRect) {
        let prior = saved.first { $0.target == id }
        discard(id)
        guard let prior, !WindowScreens.same(prior.original, actual) else { return }
        saved.append(Entry(target: id, original: prior.original, previous: actual,
                           confirmed: actual, screens: prior.screens))
    }

    mutating func destination(for id: ID, command: WindowCommand, frame: CGRect, screens: WindowScreens) throws -> CGRect? {
        guard !interrupted.contains(where: { $0.0 == id }) else { throw WindowActionFailure.stopped }
        guard let bounds = screens.usable(for: frame) else { throw WindowActionFailure.changed }
        let entry = saved.first { $0.target == id }
        if let entry, !WindowScreens.same(entry.confirmed, frame) {
            discard(id)
            if command == .restore || command == .undo { throw WindowActionFailure.changed }
        }
        switch command {
        case let .place(layout, display):
            let chosen = display ?? bounds
            guard screens.frames.contains(chosen) else { throw WindowActionFailure.changed }
            let goal = layout.frame(in: chosen)
            return WindowScreens.same(goal, frame) ? nil : goal
        case .restore, .undo:
            guard let entry else { throw WindowActionFailure.nothing }
            let desired = command == .undo ? entry.previous : entry.original
            return entry.screens == screens ? desired : WindowScreens.fit(desired, in: bounds)
        case .preview:
            return nil
        }
    }
}

enum WindowAdjustment {
    case position(CGPoint), size(CGSize)
}

struct WindowPlacement {
    let read: () throws -> CGRect
    enum Check { case beforeWrite, readback }
    let validate: (Check) throws -> Void
    let write: (WindowAdjustment) throws -> Void
    var refused: (_ requested: CGRect, _ measured: CGRect) -> Void = { _, _ in }

    struct PartialResize: Error {
        let frame: CGRect
    }

    // A window may stop at a size limit. Only recognize a stable, bounded size
    // change at the same origin. Never retry or move it to finish the command.
    private func checkResize(_ observed: CGRect, from prior: CGRect, toward expected: CGRect) throws -> Never {
        func between(_ value: CGFloat, _ a: CGFloat, _ b: CGFloat) -> Bool {
            (min(a, b)...max(a, b)).contains(value)
        }
        guard observed.origin == prior.origin,
              between(observed.width, prior.width, expected.width),
              between(observed.height, prior.height, expected.height) else { throw WindowActionFailure.unsafe }
        Thread.sleep(forTimeInterval: 0.30)
        do {
            try validate(.beforeWrite)
            guard try read() == observed else { throw WindowActionFailure.unsafe }
        } catch { throw WindowActionFailure.unsafe }
        throw PartialResize(frame: observed)
    }

    // Shrink before moving, then grow. Never chase a user or retry a timed-out write.
    func apply(from start: CGRect, to end: CGRect, simulateFailure: Bool = false) throws -> CGRect {
        var last = start
        var issued = false
        func step(_ adjustment: WindowAdjustment) throws {
            try validate(.beforeWrite)
            guard WindowScreens.same(try read(), last) else { throw WindowActionFailure.changed }
            var expected = last
            switch adjustment {
            case .position(let point): expected.origin = point
            case .size(let size): expected.size = size
            }
            issued = true
            try write(adjustment)
            var measured = last
            for _ in 0..<16 {
                Thread.sleep(forTimeInterval: 0.025)
                measured = try read()
                if WindowScreens.same(measured, expected) {
                    // Browsers can report the destination while the visible animation
                    // is still running. The next setter would interrupt that change.
                    Thread.sleep(forTimeInterval: 0.30)
                    let settled = try read()
                    guard WindowScreens.same(settled, expected) else { throw WindowActionFailure.unsafe }
                    last = settled
                    return
                }
            }
            if WindowScreens.same(measured, last) {
                refused(expected, measured)
                throw WindowActionFailure.refused
            }
            guard case .size = adjustment else { throw WindowActionFailure.unsafe }
            try checkResize(measured, from: last, toward: expected)
        }
        func place(_ goal: CGRect, simulate: Bool) throws -> CGRect {
            let small = CGSize(width: min(last.width, goal.width), height: min(last.height, goal.height))
            if small != last.size { try step(.size(small)) }
            if last.origin != goal.origin { try step(.position(goal.origin)) }
            if simulate && issued { throw WindowActionFailure.refused }
            if !WindowScreens.same(last, goal) { try step(.size(goal.size)) }
            if simulate { throw WindowActionFailure.refused }
            // Reading the captured window cannot redirect a write if the controls regained focus.
            try validate(.readback)
            let actual = try read()
            guard WindowScreens.same(actual, goal) else {
                refused(goal, actual)
                throw WindowActionFailure.refused
            }
            return actual
        }
        do { return try place(end, simulate: simulateFailure) }
        catch {
            if error is PartialResize { throw error }
            guard issued else { throw error }
            if let failure = error as? WindowActionFailure, failure == .busy || failure == .unsafe {
                throw WindowActionFailure.unsafe
            }
            do {
                try validate(.beforeWrite)
                let current = try read()
                if !WindowScreens.same(current, start) {
                    guard WindowScreens.same(current, last) else { throw WindowActionFailure.unsafe }
                    _ = try place(start, simulate: false)
                }
            } catch { throw WindowActionFailure.unsafe }
            throw WindowActionFailure.refused
        }
    }
}
