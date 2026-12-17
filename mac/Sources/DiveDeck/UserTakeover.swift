import AppKit

/// Tags Dive Deck's own mouse and key events so they never look like the user.
enum SyntheticInput {
    static let marker: Int64 = 0x44445645
    @MainActor private static var lastSent = -Double.infinity

    @MainActor
    static func mark(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        lastSent = ProcessInfo.processInfo.systemUptime
    }

    @MainActor
    static func sent(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == marker ||
            ProcessInfo.processInfo.systemUptime - lastSent < 0.35
    }
}

/// Two presses of Esc within one second.
struct DoubleEscape {
    private var last: TimeInterval?

    mutating func press(at time: TimeInterval) -> Bool {
        if let previous = last, time >= previous, time - previous <= 1 {
            last = nil
            return true
        }
        last = time
        return false
    }
}

/// Ignores a bumped desk. Deliberate movement adds up quickly.
struct PointerNudge {
    private var travelled = 0.0
    private var last = -Double.infinity

    mutating func move(_ distance: Double, at time: TimeInterval) -> Bool {
        if time - last > 0.5 { travelled = 0 }
        last = time
        travelled += distance
        guard travelled >= 40 else { return false }
        travelled = 0
        return true
    }
}

/// Watches for the person at the Mac while a task runs. Nothing is stored:
/// keys are only compared with Esc and Control–Space.
@MainActor
final class UserTakeover {
    private var monitors: [Any] = []
    private var escape = DoubleEscape()
    private var nudge = PointerNudge()
    private let active: () -> Bool
    private let pause: () -> Void
    private let stop: () -> Void

    init(active: @escaping () -> Bool, pause: @escaping () -> Void, stop: @escaping () -> Void) {
        self.active = active
        self.pause = pause
        self.stop = stop
    }

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged,
                                           .scrollWheel, .keyDown]
        // Global monitors only see input meant for other apps. Typing a
        // correction in Dive Deck therefore never pauses the task.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { _ = self?.escaped(event) }
            return event
        }) { monitors.append(local) }
    }

    func end() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func escaped(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == 53 else { return false }
        if !event.isARepeat, escape.press(at: event.timestamp) { stop() }
        return true
    }

    private func receive(_ event: NSEvent) {
        guard active(), !SyntheticInput.sent(event) else {
            // Esc must work even during Dive Deck's own input.
            if event.type == .keyDown { _ = escaped(event) }
            return
        }
        if escaped(event) { return }
        switch event.type {
        case .keyDown:
            if event.keyCode == 49, event.modifierFlags.contains(.control) { return }
            pause()
        case .mouseMoved, .leftMouseDragged:
            if nudge.move(hypot(event.deltaX, event.deltaY), at: event.timestamp) { pause() }
        case .scrollWheel:
            if abs(event.scrollingDeltaX) + abs(event.scrollingDeltaY) > 1 { pause() }
        default:
            pause()
        }
    }
}
