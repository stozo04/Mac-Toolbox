import CoreServices
import Foundation

/// Tells when anything inside a set of folders changes (FSEvents), including files inside folders that already exist.
final class FileWatcher {
    private final class CallbackBox: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private let onChange: @Sendable ([String]) -> Void

        init(onChange: @escaping @Sendable ([String]) -> Void) { self.onChange = onChange }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        func deliver(_ paths: [String]) {
            lock.lock()
            let active = !cancelled
            lock.unlock()
            if active { onChange(paths) }
        }
    }

    private var stream: FSEventStreamRef?
    private var callbackBox: CallbackBox?
    private let onChange: @Sendable ([String]) -> Void
    private let queue = DispatchQueue(label: "toolbox.filewatcher", qos: .utility)
    let paths: [String]
    let latency: TimeInterval

    init(paths: [String], latency: TimeInterval = 1, onChange: @escaping @Sendable ([String]) -> Void) {
        self.paths = paths
        self.latency = latency
        self.onChange = onChange
    }

    deinit { stop() }

    @discardableResult
    func start() -> Bool {
        guard stream == nil, !paths.isEmpty else { return stream != nil }
        let box = CallbackBox(onChange: onChange)
        let retain: CFAllocatorRetainCallBack = { info in
            guard let info else { return nil }
            _ = Unmanaged<CallbackBox>.fromOpaque(info).retain()
            return info
        }
        let release: CFAllocatorReleaseCallBack = { info in
            guard let info else { return }
            Unmanaged<CallbackBox>.fromOpaque(info).release()
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
                                           retain: retain, release: release, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let made = FSEventStreamCreate(nil, Self.callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return false }
        FSEventStreamSetDispatchQueue(made, queue)
        guard FSEventStreamStart(made) else {
            FSEventStreamInvalidate(made)
            FSEventStreamRelease(made)
            return false
        }
        callbackBox = box
        stream = made
        return true
    }

    func stop() {
        callbackBox?.cancel()
        callbackBox = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private static let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
        guard let info else { return }
        let box = Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue()
        let list = (unsafeBitCast(eventPaths, to: NSArray.self) as? [String]) ?? []
        box.deliver(Array(list.prefix(count)))
    }
}
