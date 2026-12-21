import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

@_silgen_name("CGSIsSymbolicHotKeyEnabled") private func CGSIsSymbolicHotKeyEnabled(_ hotKey: Int32) -> Bool
@_silgen_name("CGSSetSymbolicHotKeyEnabled") @discardableResult private func CGSSetSymbolicHotKeyEnabled(_ hotKey: Int32, _ isEnabled: Bool) -> CGError
@_silgen_name("_AXUIElementGetWindow") private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

struct SwitcherItem {
    struct Window { let id: CGWindowID, bounds: CGRect, title: String }
    let app: NSRunningApplication, window: Window?
    var title: String { window?.title.isEmpty == false ? window!.title : app.localizedName ?? "" }
}

final class Switcher {
    private static let nativeKeys: [Int32] = [1, 2]
    private static let canCapture = CGPreflightScreenCaptureAccess()
    private let panel = SwitcherPanel()
    private var hotKeys: [HotKey] = [], sessionKeys: [HotKey] = [], observers: [NSObjectProtocol] = []
    private var recent: [pid_t] = [], items: [SwitcherItem] = [], previews: [Int: CGImage] = [:], selected = 0, session = 0
    private var poll: Timer?, reveal: DispatchWorkItem?
    init() {
        panel.onHover = { [weak self] in self?.select($0) }
        panel.onClick = { [weak self] in
            self?.select($0)
            self?.commit()
        }
    }
    func start() -> Bool {
        let previous = Self.nativeKeys.map(CGSIsSymbolicHotKeyEnabled)
        Self.nativeKeys.forEach { CGSSetSymbolicHotKeyEnabled($0, false) }
        hotKeys = [(cmdKey, 1), (cmdKey | shiftKey, -1)].compactMap { modifiers, delta in
            HotKey(keyCode: UInt32(kVK_Tab), modifiers: UInt32(modifiers)) { [weak self] in self?.step(delta) }
        }
        guard hotKeys.count == 2 else {
            hotKeys = []
            zip(Self.nativeKeys, previous).forEach { CGSSetSymbolicHotKeyEnabled($0, $1) }
            return false
        }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
        recent = Self.frontWindows().map(\.pid).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        let center = NSWorkspace.shared.notificationCenter
        func pid(_ note: Notification) -> pid_t? { (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier }
        observers = [center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                         guard let self, let pid = pid(note) else { return }
                         recent.removeAll { $0 == pid }
                         recent.insert(pid, at: 0)
                     },
                     center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                         guard let pid = pid(note) else { return }
                         self?.recent.removeAll { $0 == pid }
                     }]
        return true
    }
    func stop() {
        end()
        hotKeys = []
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        Self.nativeKeys.forEach { CGSSetSymbolicHotKeyEnabled($0, true) }
    }
    private func step(_ delta: Int) {
        guard poll == nil else {
            select((selected + delta + items.count) % items.count)
            return show()
        }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current && !$0.isTerminated }
        guard !running.isEmpty else { return }
        let byPid = Dictionary(running.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let windowed = Self.frontWindows().compactMap { entry in byPid[entry.pid].map { SwitcherItem(app: $0, window: entry.window) } }
        let shown = Set(windowed.map(\.app.processIdentifier)), rank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        items = windowed + running.enumerated().filter { !shown.contains($1.processIdentifier) }
            .map { (rank[$1.processIdentifier] ?? recent.count + $0, SwitcherItem(app: $1, window: nil)) }.sorted { $0.0 < $1.0 }.map(\.1)
        if let front = NSWorkspace.shared.frontmostApplication, let index = items.firstIndex(where: { $0.app == front }), index > 0 { items.insert(items.remove(at: index), at: 0) }
        (selected, session) = (delta > 0 ? min(1, items.count - 1) : items.count - 1, session + 1)
        capture()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            if !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) { self?.commit() }
        }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
        let reveal = DispatchWorkItem { [weak self] in self?.show() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Theme.switcherDelay, execute: reveal)
        self.reveal = reveal
    }
    private func select(_ index: Int) {
        guard poll != nil, items.indices.contains(index) else { return }
        selected = index
        panel.select(index)
    }
    private func capture() {
        guard #available(macOS 26, *), Self.canCapture else { return }
        let id = session, scale = SwitcherPanel.mouseScreen()?.backingScaleFactor ?? 2, targets = items.indices.compactMap { index in
            items[index].window.map { (index: index, window: $0.id, pixels: SwitcherCard.fit($0.bounds.size, scale: scale)) }
        }
        Previews.capture(targets) { [weak self] index, image in
            guard let self, session == id, poll != nil else { return }
            if panel.isVisible { panel.setPreview(image, at: index) } else { previews[index] = image }
        }
    }
    private func show() {
        guard poll != nil, !panel.isVisible else { return }
        reveal?.cancel()
        panel.show(items, selected: selected)
        previews.forEach { panel.setPreview($1, at: $0) }
        previews = [:]
        let keys: [(Int, () -> Void)] = [(kVK_Escape, { [weak self] in self?.end() }), (kVK_LeftArrow, { [weak self] in self?.step(-1) }), (kVK_RightArrow, { [weak self] in self?.step(1) })]
        sessionKeys = keys.compactMap { HotKey(keyCode: UInt32($0), modifiers: UInt32(cmdKey), action: $1) }
    }
    private func commit() {
        guard poll != nil else { return }
        let item = items[selected]
        end()
        Self.focus(item)
    }
    private func end() {
        poll?.invalidate()
        reveal?.cancel()
        (poll, reveal, sessionKeys, items, previews) = (nil, nil, [], [], [:])
        panel.hide()
    }
    private static func focus(_ item: SwitcherItem) {
        let app = item.app
        if let window = item.window, AXIsProcessTrusted() {
            raise(window.id, of: app.processIdentifier)
            app.activate()
        } else if app.isHidden {
            app.unhide()
            app.activate(options: .activateAllWindows)
        } else if item.window == nil, let url = app.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            app.activate(options: .activateAllWindows)
        }
    }
    private static func raise(_ id: CGWindowID, of pid: pid_t) {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }
        for window in windows {
            var windowID: CGWindowID = 0
            guard _AXUIElementGetWindow(window, &windowID) == .success, windowID == id else { continue }
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            return
        }
    }
    private static func frontWindows() -> [(pid: pid_t, window: SwitcherItem.Window)] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t, let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  bounds.width >= 50, bounds.height >= 50 else { return nil }
            return (pid, SwitcherItem.Window(id: id, bounds: bounds, title: info[kCGWindowName as String] as? String ?? ""))
        }
    }
}

@available(macOS 26, *)
private enum Previews {
    static func capture(_ targets: [(index: Int, window: CGWindowID, pixels: CGSize)], deliver: @escaping (Int, CGImage) -> Void) {
        guard !targets.isEmpty else { return }
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, _ in
            let windows = Dictionary((content?.windows ?? []).map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            for target in targets {
                guard let window = windows[target.window] else { continue }
                let config = SCScreenshotConfiguration()
                (config.width, config.height, config.showsCursor, config.ignoreShadows, config.dynamicRange) = (Int(target.pixels.width), Int(target.pixels.height), false, true, .sdr)
                SCScreenshotManager.captureScreenshot(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config) { output, _ in
                    guard let image = output?.sdrImage else { return }
                    DispatchQueue.main.async { deliver(target.index, image) }
                }
            }
        }
    }
}
