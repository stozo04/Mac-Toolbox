import AppKit
import SwiftUI

extension NSWindow {
    var isToolboxWorkspace: Bool {
        canBecomeMain && !(self is NSPanel) && identifier?.rawValue.hasPrefix(MainWindowReopener.windowID + "-") == true
    }
}

enum WindowArea: String {
    case app, menu, minimize, overlap, access, fill, layout, restore, undo, preview, settings
}

struct WindowOperation {
    let id = UUID()
    let start = ProcessInfo.processInfo.systemUptime
    let area: WindowArea

    init(_ area: WindowArea) { self.area = area }

    func log(_ message: String, _ level: LogLevel = .info, cause: Error? = nil, details: [String: String] = [:]) {
        var context = details.merging(["operation": id.uuidString, "area": area.rawValue,
                                       "elapsedMs": String(Int((ProcessInfo.processInfo.systemUptime - start) * 1000))]) { $1 }
        if let cause { context = Log.details(cause, context) }
        Log.write(level, message, "windows-manager", context)
    }
}

/// One session across page changes. The menu and page share the same target checks and Undo.
@MainActor final class WindowsManagerModel: NSObject, ObservableObject, NSMenuDelegate {
    static let shared = WindowsManagerModel()
    private var status: NSStatusItem?
    private var menuEvent: WindowOperation?
    private var pending: WindowSelection?
    private let panels = WindowPreviews()
    private let service = WindowService()
    private let minimizer = FullScreenMinimize()
    private let liveViews = FullScreenViews()
    @Published private(set) var dragOverFullScreen = false
    @Published private(set) var minimizeFullScreen = false

    func setDragOverFullScreen(_ enabled: Bool) {
        dragOverFullScreen = enabled
        defaults.set(enabled, forKey: "windowsManager.dragOverFullScreen")
        stopSnapping()
        if !enabled { liveViews.stop() }
        updateMonitor()
        WindowOperation(.settings).log(enabled ? "Drag over Full Screen enabled" : "Drag over Full Screen disabled")
    }

    func setMinimizeFullScreen(_ enabled: Bool) {
        minimizeFullScreen = enabled
        defaults.set(enabled, forKey: "windowsManager.minimizeFullScreen")
        if enabled && !paused { minimizer.start() } else { minimizer.stop() }
        WindowOperation(.settings).log(enabled ? "Full-screen minimize enabled" : "Full-screen minimize disabled")
    }

    private var monitor: Any?
    private var localPress: Any?
    private var external: ExternalEdgeDrag?
    private var picker: WindowPairPicker?
    private var offerID = UUID()
    private var edgeDrag: WindowEdgeDrag?
    private var permissions = WindowPermissionHistory()
    private var finished: CheckedContinuation<Void, Never>?
    private var quitting = false
    private var started = false
    private var openManager: (() -> Void)?
    @Published private(set) var paused = false
    @Published private(set) var inMenuBar = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
    }

    var edgeSnapping: Bool {
        get { snappingActive }
        set {
            defaults.set(newValue, forKey: "windowsManager.edgeSnapping")
            snappingActive = newValue
        }
    }

    func suspendEdgeSnapping() {
        snappingActive = false
        guide = "Toolbox couldn’t restore the window. Turn snapping back on or reopen Toolbox to try again."
    }

    @Published private var snappingActive = false {
        didSet {
            stopSnapping()
            updateMonitor()
            WindowOperation(.settings).log(edgeSnapping ? "Edge snapping enabled" : "Edge snapping disabled")
        }
    }

    private func updateMonitor() {
        if dragOverFullScreen && !quitting && !paused {
            if localPress == nil {
                localPress = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                    self?.liveViews.cancelPending()
                    return event
                }
            }
        } else if let localPress {
            NSEvent.removeMonitor(localPress)
            self.localPress = nil
        }
        guard (edgeSnapping || dragOverFullScreen) && !quitting && !paused else {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            return
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.observe(event)
        }
        if monitor == nil {
            guide = "Couldn’t monitor window drags. Turn the option off and back on."
            WindowOperation(.settings).log("Mouse monitor unavailable", .warning, cause: WindowActionFailure.unavailable)
        }
    }
    @Published var selectedApp: WindowOwner?
    @Published var apps: [WindowOwner] = []
    private static let chooseApp = "Choose the app whose front window you want to arrange."
    @Published var guide = WindowsManagerModel.chooseApp
    @Published var working = false
    @Published var screens = WindowScreens.current()
    @Published var displayIndex: Int?

    func start(open: @escaping () -> Void) {
        openManager = open
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(appClosed),
                              name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(switchedSpace),
                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelMenu),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillMove),
            name: NSWindow.willMoveNotification, object: nil)
        QuitPreparation.shared.addCleanup(patience: .seconds(8)) { [weak self] in
            guard let self else { return nil }
            self.quitting = true
            self.updateMonitor()
            self.minimizer.stop()
            self.cancelMenu()
            let returns = self.liveViews.returns.finishForQuit()
            guard self.working else { return returns }
            return Task { @MainActor in
                if self.working { await withCheckedContinuation { self.finished = $0 } }
                await returns?.value
            }
        }
        dragOverFullScreen = defaults.bool(forKey: "windowsManager.dragOverFullScreen")
        if defaults.bool(forKey: "windowsManager.edgeSnapping") { snappingActive = true }
        else if dragOverFullScreen { updateMonitor() }
        minimizeFullScreen = defaults.bool(forKey: "windowsManager.minimizeFullScreen")
        if minimizeFullScreen { minimizer.start() }
        if defaults.bool(forKey: "windowsManager.menu") { setMenuBar(true) }
    }

    func setMenuBar(_ enabled: Bool) {
        guard enabled != inMenuBar else { return }
        if enabled {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Windows Manager")
            item.button?.toolTip = "Windows Manager"
            let menu = NSMenu()
            menu.delegate = self
            menu.autoenablesItems = false
            item.menu = menu
            status = item
        } else if let status {
            NSStatusBar.system.removeStatusItem(status)
            self.status = nil
        }
        inMenuBar = enabled
        defaults.set(enabled, forKey: "windowsManager.menu")
        WindowOperation(.settings).log(enabled ? "Menu bar enabled" : "Menu bar hidden")
    }

    private func stopSnapping() {
        panels.hideDestination()
        edgeDrag?.cancel()
        external?.cancel()
        external = nil
        offerID = UUID()
        picker?.orderOut(nil)
        picker = nil
    }

    private func observe(_ event: NSEvent) {
        guard edgeSnapping || dragOverFullScreen, !paused, !quitting, !working,
              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != LiveWindowSource.marker else { return }
        switch event.type {
        case .leftMouseDown:
            liveViews.cancelPending()
            stopSnapping()
            if !event.modifierFlags.contains(.option) {
                external = ExternalEdgeDrag(panels: panels, down: event.cgEvent?.location, snapping: edgeSnapping,
                                            liveViews: dragOverFullScreen ? liveViews : nil)
            }
        case .leftMouseDragged: external?.begin()
        case .leftMouseUp:
            external?.finish(model: self, release: event.cgEvent?.location)
        default: break
        }
    }

    func snap(_ request: WindowSnap) {
        guard edgeSnapping, !paused, !quitting, !working, request.pair.screens == .current() else { return }
        let pair = request.pair
        let selection = service.select(owner: request.choice?.target.owner, undo: request.choice != nil)
        execute(.place(pair.side, display: pair.display), selection: selection, fromMenu: true, snap: request)
    }

    func offer(_ pair: WindowPair, after id: CGWindowID, first: WindowSelection? = nil) {
        guard edgeSnapping, pair.canOffer(after: id, in: WindowPinMonitor.shared.current()) else { return }
        let token = UUID()
        offerID = token
        let owners = NSWorkspace.shared.runningApplications.compactMap(WindowOwner.init(running:))
        service.choices(excluding: WindowPinMonitor.shared.current(), owners: owners) { [weak self] choices in
            guard let self, self.offerID == token, !choices.isEmpty, self.edgeSnapping,
                  !self.paused, !self.quitting, !self.working, pair.screens == .current() else { return }
            guard pair.canOffer(after: id, in: WindowPinMonitor.shared.current()) else { return }
            let picker = WindowPairPicker(pair: pair, choices: choices) { [weak self] choice in
                self?.snap(WindowSnap(pair: pair, draggedID: id, choice: choice, first: first))
            }
            picker.onDismiss = { [weak self] in self?.picker = nil }
            self.picker = picker
            picker.makeKeyAndOrderFront(nil)
            WindowOperation(.layout).log("Offered windows for the other half")
        }
    }

    @objc func windowWillMove(_ notification: Notification) {
        guard edgeSnapping || dragOverFullScreen, !paused, !working, !quitting,
              NSEvent.pressedMouseButtons & 1 != 0,
              let window = notification.object as? NSWindow,
              window.isToolboxWorkspace, window.styleMask.contains(.resizable), !window.styleMask.contains(.fullScreen) else { return }
        stopSnapping()
        edgeDrag = WindowEdgeDrag(window: window, model: self, panels: panels, liveViews: dragOverFullScreen ? liveViews : nil)
    }

    @objc private func appClosed(_ event: Notification) {
        if let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            minimizer.appClosed(app.processIdentifier)
            WindowPinMonitor.shared.appClosed(app.processIdentifier)
        }
    }

    @objc private func switchedSpace() {
        service.switchedSpace()
        cancelMenu()
    }

    @objc private func cancelMenu() {
        liveViews.stop()
        stopSnapping()
        panels.hideDestination()
        pending = nil
        refreshControls()
        status?.menu?.cancelTracking()
    }

    func refreshControls() {
        let available = NSWorkspace.shared.runningApplications.compactMap(WindowOwner.init(running:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let selectedApp, !available.contains(selectedApp) {
            self.selectedApp = nil
            guide = "That app closed. Choose another app."
        }
        apps = available
        let current = WindowScreens.current()
        if screens != current {
            displayIndex = nil
            screens = current
            guide = "Displays changed. Check the destination before moving."
        }
    }

    func choose(_ owner: WindowOwner?) {
        selectedApp = owner
        guide = owner == nil ? Self.chooseApp : "Preview Target outlines the app’s front window."
        WindowOperation(.settings).log("Changed app selection")
    }

    func togglePause() {
        guard !working else { return }
        paused.toggle()
        if minimizeFullScreen {
            if paused { minimizer.stop() } else { minimizer.start() }
        }
        updateMonitor()
        if paused { liveViews.stop(); stopSnapping(); panels.hideDestination() }
        status?.button?.appearsDisabled = paused
        WindowOperation(.app).log(paused ? "Paused" : "Resumed")
    }

    @objc private func pause() {
        selected()
        togglePause()
    }

    @objc private func controls() {
        selected()
        openManager?()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === status?.menu else { return }
        stopSnapping()
        refreshControls()
        menu.removeAllItems()
        menuEvent = WindowOperation(.menu)
        menuEvent?.log("Opened")
        func add(_ title: String, _ icon: String, _ action: Selector, _ key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            menu.addItem(item)
        }
        pending = paused || working ? nil : service.select()
        for command in WindowCommand.controls {
            if command == .undo {
                addDisplayMenus(to: menu, screens: pending?.screens ?? .current())
                menu.addItem(.separator())
            }
            add(command.title, command.icon, #selector(menuAction(_:)))
            menu.items.last?.representedObject = command
            menu.items.last?.isEnabled = pending != nil && (command == .undo || pending?.owner != nil)
        }
        let hint = pending?.owner == nil ? "Select an app window to use Fill." : "Finder can overlap a filled window."
        menu.addItem(NSMenuItem.sectionHeader(title: hint))
        menu.addItem(.separator())
        add("Open Windows Manager", "macwindow", #selector(controls))
        add(paused ? "Resume Windows Manager" : "Pause Windows Manager",
            paused ? "play" : "pause", #selector(pause))
        menu.items.last?.isEnabled = !working
    }

    private func addDisplayMenus(to menu: NSMenu, screens: WindowScreens) {
        for display in screens.orderedDisplays {
            let title = screens.label(for: display)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "display", accessibilityDescription: nil)
            let choices = NSMenu(title: title)
            choices.delegate = self
            choices.autoenablesItems = false
            for layout in WindowLayout.allCases {
                if [.topLeft, .first, .fill].contains(layout) { choices.addItem(.separator()) }
                let option = NSMenuItem(title: layout.rawValue, action: #selector(menuAction(_:)), keyEquivalent: "")
                option.target = self
                option.representedObject = WindowCommand.place(layout, display: display)
                option.image = layout.menuIcon
                choices.addItem(option)
            }
            item.submenu = choices
            item.isEnabled = pending?.owner != nil
            menu.addItem(item)
        }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard let selection = pending, let command = item?.representedObject as? WindowCommand,
              case let .place(layout, display?) = command, selection.screens == .current() else {
            panels.hideDestination()
            return
        }
        panels.showDestination(selection.screens.flip(layout.frame(in: display)))
    }

    func menuDidClose(_ menu: NSMenu) {
        panels.hideDestination()
        guard menu === status?.menu else { return }
        let event = menuEvent
        DispatchQueue.main.async { [weak self] in
            if self?.menuEvent?.id == event?.id {
                event?.log("Cancelled")
                self?.pending = nil
                self?.menuEvent = nil
            }
        }
    }

    private func selected() {
        panels.hideDestination()
        menuEvent?.log("Selected command")
        menuEvent = nil
        pending = nil
    }

    @objc private func menuAction(_ item: NSMenuItem) {
        guard let pending, let command = item.representedObject as? WindowCommand else { return }
        selected()
        execute(command, selection: pending, fromMenu: true)
    }

    func run(_ command: WindowCommand) {
        guard !quitting, !paused, !working else { return }
        if command == .undo {
            execute(command, selection: service.select(undo: true))
            return
        }
        guard let owner = selectedApp, let app = NSRunningApplication(processIdentifier: owner.pid),
              WindowOwner(running: app) == owner else {
            refreshControls()
            guide = "Choose an open app first."
            WindowOperation(command.area).log("No selected app available", .warning)
            return
        }
        // Check Toolbox’s current grant only when asked to act.
        let allowed = AccessibilityAccess.canControl(owner.bundle)
        if permissions.changed(owner.bundle, allowed: allowed) {
            WindowOperation(.access).log(allowed ? "Access available" : "Access unavailable", allowed ? .info : .warning)
        }
        guard allowed else {
            guide = WindowActionFailure.permission.userMessage
            WindowOperation(command.area).log("Toolbox access unavailable")
            return
        }
        var action = command
        if case .place(let layout, _) = command, let index = displayIndex {
            guard screens == .current(), screens.orderedDisplays.indices.contains(index) else {
                refreshControls()
                WindowOperation(.layout).log("Display selection expired", .warning)
                return
            }
            action = .place(layout, display: screens.orderedDisplays[index])
        }
        execute(action, selection: service.select(owner: owner))
    }

    private func execute(_ command: WindowCommand, selection: WindowSelection, fromMenu: Bool = false, snap: WindowSnap? = nil) {
        guard !quitting, !working, !paused else { return }
        working = true
        service.perform(command, selection: selection, snap: snap) { [weak self] result in
            guard let self else { return }
            self.working = false
            if self.quitting {
                self.finished?.resume()
                self.finished = nil
                return
            }
            if let snap, case .complete = result {
                if snap.choice == nil,
                   let placed = DesktopWindow.visible().first(where: { $0.id == snap.draggedID }),
                   let pair = snap.pair.fitting(width: placed.frame.width) {
                    self.offer(pair.reversed(), after: snap.draggedID, first: selection)
                }
                return
            }
            self.receive(result, fromMenu: fromMenu)
        }
    }

    // A command from another app must never navigate away from an active Toolbox task.
    private func receive(_ result: WindowFeedback, fromMenu: Bool) {
        panels.show(result) { message in
            if !fromMenu { guide = message }
        }
    }
}
