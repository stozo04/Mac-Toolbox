import AppKit
import SwiftUI

extension NSWindow {
    var isToolboxWorkspace: Bool {
        canBecomeMain && !(self is NSPanel) && identifier?.rawValue.hasPrefix(MainWindowReopener.windowID + "-") == true
    }
}

enum WindowArea: String {
    case app, menu, access, fill, layout, restore, undo, preview, settings
}

struct WindowOperation {
    let id = UUID()
    let start = ProcessInfo.processInfo.systemUptime
    let area: WindowArea

    init(_ area: WindowArea) { self.area = area }

    func log(_ message: String, _ level: LogLevel = .info, cause: Error? = nil) {
        var context = ["operation": id.uuidString, "area": area.rawValue,
                       "elapsedMs": String(Int((ProcessInfo.processInfo.systemUptime - start) * 1000))]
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
    private var edgeDrag: WindowEdgeDrag?
    private var permissions = WindowPermissionHistory()
    private var finished: CheckedContinuation<Void, Never>?
    private var quitting = false
    private var started = false
    private var openManager: (() -> Void)?
    @Published private(set) var paused = false
    @Published private(set) var inMenuBar = false
    @Published private(set) var trusted = false
    @Published var accessNote = ""
    @Published var edgeSnapping = false {
        didSet {
            if !edgeSnapping { edgeDrag?.cancel() }
            WindowOperation(.settings).log(edgeSnapping ? "Window edge trial enabled" : "Window edge trial disabled")
        }
    }
    @Published var selectedApp: WindowOwner?
    @Published var apps: [WindowOwner] = []
    @Published var guide = "Choose the app whose front window you want to arrange."
    @Published var working = false
    @Published var screens = WindowScreens.current()
    @Published var displayIndex: Int?

    func start(open: @escaping () -> Void) {
        openManager = open
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(switchedSpace),
                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelMenu),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillMove),
            name: NSWindow.willMoveNotification, object: nil)
        QuitPreparation.shared.addCleanup(patience: .seconds(8)) { [weak self] in
            guard let self else { return nil }
            self.quitting = true
            self.cancelMenu()
            guard self.working else { return nil }
            return Task { @MainActor in
                if self.working { await withCheckedContinuation { self.finished = $0 } }
            }
        }
        if UserDefaults.standard.bool(forKey: "windowsManager.menu") { setMenuBar(true) }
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
        UserDefaults.standard.set(enabled, forKey: "windowsManager.menu")
        WindowOperation(.settings).log(enabled ? "Menu bar enabled" : "Menu bar hidden")
    }

    @objc func windowWillMove(_ notification: Notification) {
        edgeDrag?.cancel()
        guard edgeSnapping, !paused, !working, !quitting,
              NSEvent.pressedMouseButtons & 1 != 0,
              let window = notification.object as? NSWindow,
              window.isToolboxWorkspace, window.styleMask.contains(.resizable), !window.styleMask.contains(.fullScreen) else { return }
        edgeDrag = WindowEdgeDrag(window: window, model: self, panels: panels)
    }

    @objc private func switchedSpace() {
        service.switchedSpace()
        cancelMenu()
    }

    @objc private func cancelMenu() {
        edgeDrag?.cancel()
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
        refreshAccess()
    }

    func choose(_ owner: WindowOwner?) {
        selectedApp = owner
        accessNote = ""
        refreshAccess()
        if owner == nil {
            guide = "Choose the app whose front window you want to arrange."
        } else {
            guide = trusted ? "Preview Target outlines the app’s front window." : "Click Request Access under Permissions to arrange this app."
        }
        WindowOperation(.settings).log("Changed app selection")
    }

    func refreshAccess() {
        guard let app = selectedApp else { trusted = false; return }
        trusted = WindowAccess.permitted(app.bundle)
        if permissions.changed(app.bundle, allowed: trusted) {
            guide = trusted ? "Access allowed. Choose an action when you’re ready." : "Click Request Access under Permissions to arrange this app."
            WindowOperation(.access).log(trusted ? "Access granted" : "Access revoked", trusted ? .info : .warning)
        }
        if trusted { accessNote = "" }
    }

    func requestAccess(prompt: (() -> Void)? = nil, open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        let operation = WindowOperation(.access)
        operation.log("Requested system access panel")
        accessNote = ""
        if let prompt { prompt() }
        else if let selectedApp, !trusted { _ = WindowAccess.permitted(selectedApp.bundle, prompt: true) }
        // macOS can suppress a previously dismissed prompt. Always navigate as well.
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        guard let url = URL(string: address), open(url) else {
            accessNote = "Open System Settings manually and follow the steps above."
            operation.log("Could not open Accessibility settings", .warning)
            return
        }
        operation.log("Opened Accessibility settings")
    }

    func togglePause() {
        guard !working else { return }
        paused.toggle()
        if paused { edgeDrag?.cancel(); panels.hideDestination() }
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
        edgeDrag?.cancel()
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
        refreshAccess()
        guard trusted else {
            guide = "Click Request Access under Permissions, then try again."
            WindowOperation(.access).log("Waiting for access")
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
        guard app.isActive || app.activate() else {
            guide = "Select the app window again."
            WindowOperation(command.area).log("Selected app could not activate", .warning)
            return
        }
        execute(action, selection: service.select(owner: owner))
    }

    private func execute(_ command: WindowCommand, selection: WindowSelection, fromMenu: Bool = false) {
        guard !quitting, !working, !paused else { return }
        working = true
        service.perform(command, selection: selection) { [weak self] result in
            guard let self else { return }
            self.working = false
            if self.quitting {
                self.finished?.resume()
                self.finished = nil
                return
            }
            self.receive(result, fromMenu: fromMenu)
        }
    }

    // A command from another app must never navigate away from an active Toolbox task.
    private func receive(_ result: WindowFeedback, fromMenu: Bool) {
        if case let .permission(owner) = result {
            if fromMenu {
                panels.show(.message("Open Mac → Windows Manager in Toolbox to allow access to this app."))
            } else {
                choose(owner)
                guide = "Allow access, then choose your action again."
            }
            return
        }
        panels.show(result) { message in
            if !fromMenu { guide = message }
        }
    }
}
