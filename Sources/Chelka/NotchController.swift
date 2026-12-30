import AppKit
import NotchCore
import SwiftUI

final class NotchPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class NotchHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class NotchController {
    let model = NotchModel()
    private var machine: NotchMachine?
    private(set) var panel: NotchPanel?
    private var monitors: [Any] = []
    private var poll: Timer?, wake: Timer?
    private var dragCount = NSPasteboard(name: .drag).changeCount
    private let downloads = DownloadWatcher()
    /// The self-test must not depend on where the real mouse is.
    var ignoresMouse = false { didSet { panel?.ignoresMouseEvents = ignoresMouse || !model.isOpen } }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func start() {
        layout()
        model.onResize = { [weak self] in self?.resize() }
        model.onAnnounce = { [weak self] in
            guard let self else { return }
            if self.ignoresMouse {   // a real task finishing during the self-test
                print("     skipped auto-open:", self.model.tasks.map { "\($0.kind.rawValue) \($0.state.rawValue)" },
                      "power", self.model.power != nil, "meeting", self.model.meeting != nil)
                return
            }
            let t = self.now
            self.update { $0.announce(at: t) }
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(taskPosted(_:)), name: taskChannel,
                                                            object: nil, suspensionBehavior: .deliverImmediately)
        model.onClose = { [weak self] in if self?.machine?.isOpen == true { self?.update { $0.hotkey() } } }
        model.onOpen = { [weak self] in if self?.machine?.isOpen == false { self?.update { $0.hotkey() } } }
        model.onKeyboard = { [weak self] in self?.setKeyboard($0) }
        model.startPlayer()
        model.startWatchers()
        AppMenu.installEditMenu()
        AppMenu.trello = model.trello
        AppMenu.closePanel = { [weak self] in self?.model.onClose() }
        AppMenu.addChat = { [weak self] in self?.model.onClose(); self?.model.chat.addChat { _ in } }
        AppMenu.addProject = { [weak self] in self?.model.onClose(); self?.model.chat.addProject { _ in } }
        AppMenu.connect = { [weak self] in self?.model.connect($0, $1) }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(demoAsked), name: demoChannel, object: nil,
                                                            suspensionBehavior: .deliverImmediately)
        AppMenu.showShortcuts = { [weak self] in self?.model.onOpen(); self?.model.section = .keys }
        downloads.start { [weak self] in $0.forEach { self?.model.apply($0) } }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .scrollWheel]
        // Global monitors see other apps' events, local ones see ours: both are needed.
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
            return e
        }) { monitors.append(l) }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseTick(); self?.model.tick() }
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        poll = t
        registerHotKey()
    }

    @objc private func demoAsked() { model.showDemoMeeting() }
    @objc private func taskPosted(_ n: Notification) {
        guard let s = n.object as? String, let e = try? JSONDecoder().decode(TaskEvent.self, from: Data(s.utf8)) else { return }
        model.apply(e)
    }

    /// Typing goes to the panel only while a field is open, then returns to the app the user was in.
    private func setKeyboard(_ on: Bool) {
        guard let panel else { return }
        panel.allowsKey = on
        if on { panel.makeKeyAndOrderFront(nil) }
        else if panel.isKeyWindow { panel.orderOut(nil); panel.orderFrontRegardless() }
    }

    static var reach: NotchGeometry.Reach {
        get { UserDefaults.standard.string(forKey: "reach").flatMap(NotchGeometry.Reach.init) ?? .wide }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "reach") }
    }
    private func geometry(_ notch: CGRect) -> NotchGeometry {
        NotchGeometry(notch: notch, panelSize: model.panelSize, reach: Self.reach, wing: model.wing,
                      screen: (NSScreen.screens.first { $0.frame.contains(CGPoint(x: notch.midX, y: notch.midY)) })?.frame ?? .zero)
    }

    private func resize() {
        guard let notch = machine?.geometry.notch else { return }
        let g = geometry(notch)
        guard g != machine?.geometry else { return }
        machine?.geometry = g
        panel?.setFrame(g.panel, display: true)
    }

    private func layout() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let f = screen.frame
        let notch: CGRect
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            notch = CGRect(x: l.maxX, y: f.maxY - screen.safeAreaInsets.top,
                           width: r.minX - l.maxX, height: screen.safeAreaInsets.top)
        } else {
            notch = CGRect(x: f.midX - 95, y: f.maxY - 28, width: 190, height: 28)
        }
        model.notchSize = notch.size
        let g = geometry(notch)
        guard g != machine?.geometry else { return }
        machine = NotchMachine(geometry: g)
        model.isOpen = false

        if panel == nil {
            let p = NotchPanel(contentRect: g.panel, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            let host = NotchHostingView(rootView: NotchView(model: model))
            host.safeAreaRegions = []
            host.sizingOptions = []
            p.contentView = host
            panel = p
        }
        panel?.ignoresMouseEvents = true
        panel?.setFrame(g.panel, display: true)
        panel?.orderFrontRegardless()
    }

    private func handle(_ e: NSEvent) {
        if ignoresMouse { return }
        let p = NSEvent.mouseLocation
        switch e.type {
        case .leftMouseDown:
            if model.section == .mirror, model.mirror.state == .asking { return }   // a click on the system question
            update { $0.click(p) }
        case .scrollWheel:
            if model.isOpen, model.overRuler, let scroll = model.rulerScroll {
                let d = abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
                scroll(e.isDirectionInvertedFromDevice ? d : -d, e.hasPreciseScrollingDeltas)
                return
            }
            guard e.momentumPhase == [], !model.holdsOpen, !(model.isOpen && model.tasksOverflow) else { return }
            let down = e.isDirectionInvertedFromDevice ? e.scrollingDeltaY : -e.scrollingDeltaY
            update { $0.scroll(down: down, began: e.phase == .began, at: p) }
        default: mouseTick()
        }
    }

    private func mouseTick() {
        if ignoresMouse { return }
        let drag = NSPasteboard(name: .drag), open = machine?.isOpen == true
        if NSEvent.pressedMouseButtons & 1 == 0 {
            dragCount = drag.changeCount
            if open, model.holdsOpen { return }
        } else {
            // While the button is down only a dragged picture matters: sliders, selections and windows
            // being moved must neither open nor close the panel.
            guard drag.changeCount != dragCount, drag.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"]]) else { return }
            if open, model.section != .chat { model.section = .chat }
        }
        let p = NSEvent.mouseLocation, t = now, wing = model.wing, reach = Self.reach
        update { $0.geometry.wing = wing; $0.geometry.reach = reach; $0.mouse(p, at: t) }
    }

    func update(_ change: (inout NotchMachine) -> Void) {
        guard var m = machine else { return }
        let wasOpen = m.isOpen
        change(&m)
        machine = m
        if m.isOpen != wasOpen {
            panel?.ignoresMouseEvents = ignoresMouse || !m.isOpen
            if m.isOpen { panel?.orderFrontRegardless() }
            model.isOpen = m.isOpen
        }
        wake?.invalidate()
        wake = nil
        if let d = m.deadline {
            let t = Timer(timeInterval: max(0.005, d - now), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.mouseTick() }
            }
            RunLoop.main.add(t, forMode: .common)
            wake = t
        }
    }

    private func toggleChat() {
        if model.isOpen, model.section == .chat { model.onClose() } else { model.onOpen(); model.section = .chat }
    }

    private func registerHotKey() {
        model.shortcuts.onPress = { [weak self] in
            if self?.ignoresMouse == true { print("     skipped a real shortcut press"); return }

            switch $0 {
            case .panel: self?.update { $0.hotkey() }
            case .chat: self?.toggleChat()
            case .screenshot: self?.model.screenshot()
            }
        }
        model.shortcuts.start()
        NSLog("Chelka started, notch %@", NSStringFromRect(machine?.geometry.notch ?? .zero))
    }
}
