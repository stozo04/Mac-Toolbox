import AppKit

enum WindowCommand: Equatable {
    case place(WindowLayout, display: CGRect? = nil)
    case restore, undo, preview
    static let fill = WindowCommand.place(.fill)
    static let controls: [WindowCommand] = [.fill, .restore, .place(.left), .place(.right), .undo, .preview]

    var isHalf: Bool {
        if case .place(let side, _) = self { return side == .left || side == .right }
        return false
    }

    var title: String {
        switch self {
        case .place(let layout, _): return layout.rawValue
        case .restore: return "Restore Window"
        case .undo: return "Undo Last Arrangement"
        case .preview: return "Preview Target"
        }
    }

    var icon: String {
        switch self {
        case .place(.left, _): return "rectangle.lefthalf.filled"
        case .place(.right, _): return "rectangle.righthalf.filled"
        case .place: return "rectangle.inset.filled"
        case .restore: return "rectangle.compress.vertical"
        case .undo: return "arrow.uturn.backward"
        case .preview: return "viewfinder"
        }
    }

    var area: WindowArea {
        switch self {
        case .place(.fill, _): return .fill
        case .place: return .layout
        case .restore: return .restore
        case .undo: return .undo
        case .preview: return .preview
        }
    }
}

struct WindowSelection: Sendable {
    let owner: WindowOwner?
    let screens: WindowScreens
    let foregroundPID: pid_t?

    func stillTargets(_ target: WindowOwner, frontmostPID: pid_t?) -> Bool {
        // The picker names the target. A menu command instead captures the front app.
        // Neither may continue through a switch to another app during placement.
        foregroundPID != nil && foregroundPID == frontmostPID && owner == target
    }

    // Accessed only by the service's serial queue.
    fileprivate final class Capture: @unchecked Sendable { var result: Result<WindowTarget, Error>? }
    fileprivate let capture = Capture()
}

enum WindowFeedback {
    case outline(CGRect), message(String), complete(String)
}

private func dimensions(_ size: CGSize) -> String {
    String(format: "%.1f × %.1f points", size.width, size.height)
}

extension WindowOperation {
    func logRefusal(requested: CGRect, measured: CGRect) {
        func placement(_ frame: CGRect) -> String {
            "\(dimensions(frame.size)) at " + String(format: "%.1f, %.1f", frame.minX, frame.minY)
        }
        // The failure trail keeps only 80 characters per event, including the category.
        log("Requested \(placement(requested))")
        log("Stayed at \(placement(measured))")
    }
}

final class WindowService {
    private var arrangements = WindowArrangements<WindowTarget>()
    func switchedSpace() {
        worker.async { self.arrangements.clearUndo() }
    }
    private let worker = DispatchQueue(label: "Toolbox.window-actions", qos: .userInitiated)

    @MainActor func select(owner: WindowOwner? = nil, undo: Bool = false) -> WindowSelection {
        let front = NSWorkspace.shared.frontmostApplication
        let selection = WindowSelection(owner: owner ?? WindowOwner.foreground(front), screens: .current(),
                                        foregroundPID: front?.processIdentifier)
        if undo { return selection }
        worker.async {
            selection.capture.result = Result { try WindowTarget.focused(selection.owner) }
        }
        return selection
    }

    func choices(excluding pins: [WindowPin], owners: [WindowOwner], finish: @escaping ([WindowChoice]) -> Void) {
        worker.async {
            let choices = WindowChoice.choices(excluding: pins, owners: owners)
            DispatchQueue.main.async { finish(choices) }
        }
    }

    func perform(_ command: WindowCommand, selection: WindowSelection,
                 snap: WindowSnap? = nil, finish: @escaping (WindowFeedback) -> Void) {
        worker.async {
            let op = WindowOperation(command.area)
            op.log("Started \(command.title)")
            let undo = command == .undo
            let saved = self.arrangements.undo
            let feedback: WindowFeedback
            var app: String?
            do {
                let candidate = try undo ? saved : snap?.choice?.target ?? selection.capture.result?.get()
                guard let target = candidate else { throw WindowActionFailure.nothing }
                app = target.owner.bundle
                let validate = { (check: WindowPlacement.Check) in
                    if snap?.choice != nil, check == .beforeWrite,
                       selection.foregroundPID != NSWorkspace.shared.frontmostApplication?.processIdentifier {
                        throw WindowActionFailure.changed
                    }
                    try target.validate(selection: check == .beforeWrite && !undo && snap?.choice == nil ? selection : nil)
                    guard DispatchQueue.main.sync(execute: { WindowScreens.current() }) == selection.screens else {
                        throw WindowActionFailure.changed
                    }
                }
                try validate(.beforeWrite)
                let frame = try target.frame()
                guard selection.screens.usable(for: frame) != nil else {
                    throw WindowActionFailure.changed
                }
                if let snap { try snap.validate(target, frame: frame) }
                let before = command.isHalf ? DesktopWindow.visible() : []
                if command == .preview {
                    feedback = .outline(selection.screens.flip(frame))
                    op.log("Selected eligible window")
                } else if let goal = try self.destination(target, command: command, frame: frame, screens: selection.screens, snap: snap) {
                    op.log("Starting size \(dimensions(frame.size))")
                    let placement = WindowPlacement(read: target.frame, validate: validate, write: { change in
                        switch change {
                        case .size(let size): op.log("Requesting \(dimensions(size))")
                        case .position: op.log("Applying position")
                        }
                        do { try target.write(change) }
                        catch WindowActionFailure.busy {
                            op.log("Window write timed out", .error, cause: WindowActionFailure.busy)
                            throw WindowActionFailure.busy
                        }
                    }, refused: op.logRefusal)
                    let actual: CGRect
                    do {
                        if let snap {
                            actual = try placement.snap(from: frame, into: snap.pair) { adjusted in
                                try self.accommodate(adjusted, snap: snap, validate: validate)
                                op.log("Adjusted split for minimum window width")
                            }
                        } else {
                            actual = try placement.apply(from: frame, to: goal)
                        }
                    } catch let partial as WindowPlacement.PartialResize {
                        self.arrangements.confirm(target, original: frame, actual: partial.frame, screens: selection.screens)
                        op.log("Settled at \(dimensions(partial.frame.size))")
                        throw WindowActionFailure.partial
                    } catch WindowActionFailure.unsafe {
                        self.arrangements.stop(target, before: frame)
                        throw WindowActionFailure.unsafe
                    }
                    if case .place(let layout, _) = command {
                        self.arrangements.confirm(target, original: frame, actual: actual, screens: selection.screens)
                        feedback = .complete(layout == .fill ? "Desktop filled" : layout.rawValue)
                    } else if undo {
                        self.arrangements.didUndo(target, actual: actual)
                        feedback = .complete("Last arrangement undone")
                    } else {
                        self.arrangements.discard(target)
                        feedback = .complete("Window restored")
                    }
                    if command.isHalf {
                        self.recordPlacement(command, target: target, selection: selection, snap: snap, before: before, start: frame)
                    }
                    op.log("Confirmed all four edges within one point")
                } else {
                    op.log("Already in position, kept original frame")
                    feedback = .complete(command.area == .fill ? "Already filled" : "Already in position")
                }
                if snap?.choice != nil, selection.foregroundPID == NSWorkspace.shared.frontmostApplication?.processIdentifier {
                    AXUIElementPerformAction(target.element, kAXRaiseAction as CFString)
                }
            } catch {
                let failure = (error as? WindowActionFailure) ?? .unavailable
                if undo { self.arrangements.failedUndo(failure) }
                self.log(failure, operation: op, hasOwner: selection.owner != nil, app: app)
                feedback = .message(failure.userMessage)
            }
            DispatchQueue.main.async { finish(feedback) }
        }
    }

    private func recordPlacement(_ command: WindowCommand, target: WindowTarget, selection: WindowSelection,
                                 snap: WindowSnap?, before: [DesktopWindow], start: CGRect) {
        guard case .place(let side, let display) = command,
              let bounds = display ?? selection.screens.usable(for: start),
              let half = WindowPair(goal: side.frame(in: bounds), screens: selection.screens),
              let actual = try? target.frame(), let placed = half.fitting(width: actual.width),
              WindowScreens.same(placed.goal, actual) else { return }
        let after = DesktopWindow.visible()
        let knownID = snap.flatMap { $0.choice == nil ? $0.draggedID : nil }
        guard let window = DesktopWindow.placed(owner: target.owner, from: start, to: actual,
                                               before: before, after: after, knownID: knownID) else { return }
        let partner = try? snap?.first?.capture.result?.get()
        DispatchQueue.main.sync {
            let monitor = WindowPinMonitor.shared
            monitor.record(placed, window: window, target: target)
            if let snap, snap.choice != nil, let previous = after.first(where: { $0.id == snap.draggedID }) {
                monitor.record(placed.reversed(), window: previous, target: partner)
            }
        }
    }

    private static func failureLog(_ failure: WindowActionFailure, hasOwner: Bool) -> (message: String, level: LogLevel) {
        switch failure {
        case .unavailable: (!hasOwner ? "No external app in focus" : "No window available", .warning)
        case .unsupported: ("Unsupported window", .warning)
        case .changed: ("Window or display changed", .warning)
        case .fullScreen: ("Full Screen skipped", .warning)
        case .busy: ("Window timed out", .warning)
        case .occupied: ("Skipped a half reserved by a Toolbox snap", .info)
        case .noRoom: ("Minimum widths exceed available space", .info)
        case .nothing: ("No saved arrangement", .info)
        case .refused: ("Placement failed, original frame confirmed", .error)
        case .partial: ("Partial resize confirmed, Undo available", .warning)
        case .unsafe: ("Cannot verify recovery, stopped this window", .critical)
        case .stopped: ("Window still blocked pending restart", .warning)
        case .permission: ("Access unavailable", .warning)
        }
    }

    private func log(_ failure: WindowActionFailure, operation op: WindowOperation, hasOwner: Bool, app: String?) {
        let (message, level) = Self.failureLog(failure, hasOwner: hasOwner)
        op.log(message, level, cause: level == .info ? nil : failure, details: app.map { ["app_bundle": $0] } ?? [:])
    }

    private func destination(_ target: WindowTarget, command: WindowCommand, frame: CGRect,
                             screens: WindowScreens, snap: WindowSnap?) throws -> CGRect? {
        let normal = try arrangements.destination(for: target, command: command, frame: frame, screens: screens)
        if let snap { return WindowScreens.same(frame, snap.pair.goal) ? nil : snap.pair.goal }
        guard command.isHalf, case .place(let side, let display) = command,
              let bounds = display ?? screens.usable(for: frame),
              let half = WindowPair(goal: side.frame(in: bounds), screens: screens) else { return normal }
        let pins = DispatchQueue.main.sync { WindowPinMonitor.shared.current() }.filter { $0.target != target }
        guard half.available(in: pins, excluding: kCGNullWindowID) else { throw WindowActionFailure.occupied }
        let goal = half.respecting(pins, excluding: kCGNullWindowID).goal
        return WindowScreens.same(frame, goal) ? nil : goal
    }

    private func accommodate(_ adjusted: WindowPair, snap: WindowSnap,
                             validate: @escaping (WindowPlacement.Check) throws -> Void) throws {
        let pair = snap.pair
        let visible = DesktopWindow.visible()
        guard snap.choice != nil else {
            let pins = DispatchQueue.main.sync { WindowPinMonitor.shared.current(visible) }
            guard adjusted.other.width >= WindowGalleryLayout.minimumWidth,
                  pair.reversed().available(in: pins, excluding: snap.draggedID) else { throw WindowActionFailure.noRoom }
            return
        }
        guard let first = visible.first(where: { $0.id == snap.draggedID }),
              WindowScreens.same(first.frame, pair.other) else { throw WindowActionFailure.changed }
        // A first window wider than its half already demonstrated its minimum.
        guard pair.other == pair.reversed().side.frame(in: pair.display) else { throw WindowActionFailure.noRoom }
        try validate(.beforeWrite)
        if first.pid == ProcessInfo.processInfo.processIdentifier {
            try DispatchQueue.main.sync {
                guard let window = NSApp.window(withWindowNumber: Int(first.id)), window.isToolboxWorkspace,
                      WindowScreens.current() == pair.screens, WindowScreens.same(window.frame, pair.screens.flip(pair.other)) else {
                    throw WindowActionFailure.changed
                }
                let goal = pair.screens.flip(adjusted.other)
                guard goal.width >= window.minSize.width, window.contentRect(forFrameRect: goal).width >= window.contentMinSize.width else {
                    throw WindowActionFailure.noRoom
                }
                let result = WindowEdge.place(goal, read: { window.frame }) {
                    window.setFrame($0, display: true, animate: false)
                }
                if result == .unsafe { throw WindowActionFailure.unsafe }
                guard result == .placed else { throw WindowActionFailure.noRoom }
            }
            return
        }
        guard let partner = try snap.first?.capture.result?.get(), first.matches(partner.owner, try partner.frame()) else {
            throw WindowActionFailure.changed
        }
        let placement = WindowPlacement(read: partner.frame, validate: { check in
            try validate(check)
            try partner.validate(selection: nil)
        }, write: partner.write)
        do {
            try placement.makeRoom(from: first.frame, for: adjusted.other)
        } catch WindowActionFailure.unsafe {
            arrangements.stop(partner, before: first.frame)
            throw WindowActionFailure.unsafe
        }
        arrangements.confirm(partner, original: first.frame, actual: adjusted.other, screens: pair.screens)
    }
}
