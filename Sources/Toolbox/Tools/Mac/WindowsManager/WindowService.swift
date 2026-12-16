import AppKit

enum WindowCommand: Equatable {
    case place(WindowLayout, display: CGRect? = nil)
    case restore, undo, preview
    static let fill = WindowCommand.place(.fill)
    static let controls: [WindowCommand] = [.fill, .restore, .place(.left), .place(.right), .undo, .preview]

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

    func perform(_ command: WindowCommand, selection: WindowSelection,
                 finish: @escaping (WindowFeedback) -> Void) {
        worker.async {
            let op = WindowOperation(command.area)
            func dimensions(_ size: CGSize) -> String {
                String(format: "%.1f × %.1f points", size.width, size.height)
            }
            op.log("Started \(command.title)")
            let undo = command == .undo
            let saved = self.arrangements.undo
            let feedback: WindowFeedback
            do {
                let candidate = try undo ? saved : selection.capture.result?.get()
                guard let target = candidate else { throw WindowActionFailure.nothing }
                let validate = { (check: WindowPlacement.Check) in
                    try target.validate(selection: check == .beforeWrite && !undo ? selection : nil)
                    guard DispatchQueue.main.sync(execute: { WindowScreens.current() }) == selection.screens else {
                        throw WindowActionFailure.changed
                    }
                }
                try validate(.beforeWrite)
                let frame = try target.frame()
                guard selection.screens.usable(for: frame) != nil else {
                    throw WindowActionFailure.changed
                }
                if command == .preview {
                    feedback = .outline(selection.screens.flip(frame))
                    op.log("Selected eligible window")
                } else if let goal = try self.arrangements.destination(for: target, command: command,
                                                                       frame: frame, screens: selection.screens) {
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
                    })
                    let actual: CGRect
                    do {
                        actual = try placement.apply(from: frame, to: goal, simulateFailure: false)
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
                    op.log("Confirmed all four edges within one point")
                } else {
                    op.log("Already in position, kept original frame")
                    feedback = .complete(command.area == .fill ? "Already filled" : "Already in position")
                }
            } catch {
                let failure = (error as? WindowActionFailure) ?? .unavailable
                if undo { self.arrangements.failedUndo(failure) }
                switch failure {
                case .unavailable: op.log(selection.owner == nil ? "No external app in focus" : "No window available", .warning, cause: failure)
                case .unsupported: op.log("Unsupported window", .warning, cause: failure)
                case .changed: op.log("Window or display changed", .warning, cause: failure)
                case .fullScreen: op.log("Full Screen skipped", .warning, cause: failure)
                case .busy: op.log("Window timed out", .warning, cause: failure)
                case .nothing: op.log("No saved arrangement")
                case .refused: op.log("Placement failed, original frame confirmed", .error, cause: failure)
                case .partial: op.log("Partial resize confirmed, Undo available", .warning, cause: failure)
                case .unsafe: op.log("Cannot verify recovery, stopped this window", .critical, cause: failure)
                case .stopped: op.log("Window still blocked pending restart", .warning, cause: failure)
                case .permission: op.log("Access unavailable", .warning, cause: failure)
                }
                feedback = .message(failure.userMessage)
            }
            DispatchQueue.main.async { finish(feedback) }
        }
    }
}
