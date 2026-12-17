#if os(macOS)
import AppKit
import XCTest
@testable import DiveDeck

extension UserDefaults {
    /// Most speech tests cover recognition and planning, not the wake phrase.
    func allowingPlainSpeech() -> UserDefaults {
        set(false, forKey: "requireWakePhrase")
        return self
    }
}

@MainActor
final class SafetyTests: XCTestCase {
    private func item(_ label: String, role: String = "AXButton", frame: CGRect = .zero,
                      id: Int = 0) -> (info: ControlInfo, frame: CGRect) {
        (ControlInfo(id: id, role: role, label: label, rect: [0, 0, 1, 1], actions: ["AXPress", "click"], state: nil), frame)
    }

    private func asks(_ step: MacStep, _ nodes: [(info: ControlInfo, frame: CGRect)] = [], point: CGPoint? = nil,
                      afterSearch: Bool = false) -> Bool {
        if case .ask = ActionRisk.review(step, nodes: nodes, app: "Fixture", point: point, afterSearch: afterSearch) { return true }
        return false
    }

    func testRiskyAndUnreadableControlsNeedApproval() {
        let press = MacStep(action: "AXPress", id: 0, value: "")
        for label in ["Delete", "Edit → Move to Trash", "Send", "Pay now", "Buy with 1-Click", "Post", "Don’t Save", ""] {
            XCTAssertTrue(asks(press, [item(label)]), label)
        }
        for label in ["Play", "Next", "Calendar", "Payload viewer", "Poster", "7"] {
            XCTAssertFalse(asks(press, [item(label)]), label)
        }
        XCTAssertFalse(asks(press, [item("", role: "AXTextArea")]))
        XCTAssertFalse(asks(MacStep(action: "fill", id: 0, value: "Delete me"), [item("Send", role: "AXTextArea")]))
        XCTAssertFalse(asks(press, [item("How to delete old files on your Mac", role: "AXLink")]))
        XCTAssertTrue(asks(press, [item("Delete account", role: "AXLink")]))
    }

    func testPointsUseTheInnermostControlAndDragsAlwaysAsk() {
        let click = MacStep(action: "clickPoint", id: nil, value: "500,500")
        let row = item("Monday report", role: "AXRow", frame: CGRect(x: 0, y: 0, width: 300, height: 40))
        let icon = item("", frame: CGRect(x: 270, y: 10, width: 20, height: 20), id: 1)
        XCTAssertFalse(asks(click, [row, icon], point: CGPoint(x: 40, y: 20)))
        XCTAssertTrue(asks(click, [row, icon], point: CGPoint(x: 280, y: 20)))
        XCTAssertTrue(asks(click, [row, icon], point: CGPoint(x: 900, y: 900)))
        XCTAssertTrue(asks(click, [row, icon]))
        XCTAssertTrue(asks(MacStep(action: "dragPoint", id: nil, value: "1,1,2,2")))
    }

    func testShortcutsThatSendDeleteOrEscapeTheRules() {
        func key(_ value: String) -> MacStep { MacStep(action: "shortcut", id: nil, value: value) }
        for value in ["cmd+delete", "delete", "return", "cmd+return", "cmd+shift+d", "cmd+shift+q"] {
            XCTAssertTrue(asks(key(value)), value)
        }
        XCTAssertTrue(asks(key("cmd+return"), afterSearch: true))
        XCTAssertFalse(asks(key("return"), afterSearch: true))
        for value in ["cmd+n", "cmd+c", "tab", "down"] { XCTAssertFalse(asks(key(value)), value) }
        guard case .refuse = ActionRisk.review(key("cmd+space"), nodes: [], app: "Fixture") else {
            return XCTFail("Spotlight must be refused")
        }
    }

    func testBlockedApps() {
        for name in ["Terminal", "iTerm", "iTerm2", "Script Editor", "Automator", "Hammerspoon", "System Settings",
                     "Passwords", "1Password", "Keychain Access", "Terminal.app"] {
            XCTAssertNotNil(AppPolicy.reason(name: name), name)
            guard case .refuse = ActionRisk.review(MacStep(action: "openApp", id: nil, value: name), nodes: [], app: "") else {
                XCTFail(name); continue
            }
        }
        XCTAssertNotNil(AppPolicy.reason(name: "Renamed", bundle: "com.apple.Terminal"))
        for name in ["Safari", "Notes", "Calculator", "Spotify", "Music"] { XCTAssertNil(AppPolicy.reason(name: name), name) }
    }

    func testNoInputIsSentWithoutSomeoneToAsk() async {
        let controls = DesktopControls(target: { _ in .current }, trusted: { _ in true },
            find: { pid, label, _ in
                let handle = AXUIElementCreateApplication(pid)
                return DesktopTarget(pid: pid, window: handle, title: "Fixture", element: handle, frame: .zero,
                                     label: label ?? "", role: "AXButton", canPress: true, canFill: false)
            }, restore: { _ in }, press: { _ in XCTFail("Pressed without approval") }, fill: { _, _ in })
        let center = CommandCenter(observeWorkspace: false, controls: controls)
        center.mode = .act
        center.submit("Press Send")
        await center.waitForCommand()
        XCTAssertTrue(center.result.contains("Not approved"), center.result)
    }

    func testWakePhraseGatesSpeechButNotStop() {
        for text in ["Hey Dive Deck, open Notes", "hey dive deck", "Hey, DiveDeck open Notes"] {
            XCTAssertTrue(InputController.hasWakePhrase(text), text)
        }
        for text in ["Open Notes", "Dive Deck open Notes", "They dive deck"] {
            XCTAssertFalse(InputController.hasWakePhrase(text), text)
        }
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let voice = VoiceSession(), session = LiveSession()
        let center = CommandCenter(observeWorkspace: false)
        center.modelSession = session
        let inputs = InputController(voice: voice, commands: center, defaults: defaults, listen: {})
        center.mode = .act
        inputs.setMicrophone(true)
        defer { inputs.setMicrophone(false) }
        voice.onCommand?("Open a writing app")
        XCTAssertFalse(center.busy)
        voice.onCommand?("Hey Dive Deck, open a writing app")
        XCTAssertTrue(center.planning)
        voice.onCommand?("Stop")
        XCTAssertFalse(center.busy)
    }

    func testDoubleEscapeAndPointerNudge() {
        var escape = DoubleEscape()
        XCTAssertFalse(escape.press(at: 1))
        XCTAssertFalse(escape.press(at: 3))
        XCTAssertTrue(escape.press(at: 3.6))
        XCTAssertFalse(escape.press(at: 3.8))
        var nudge = PointerNudge()
        XCTAssertFalse(nudge.move(15, at: 1))
        XCTAssertFalse(nudge.move(30, at: 2), "Old movement must not add up")
        XCTAssertTrue(nudge.move(15, at: 2.1))
    }

    func testTakeoverPausesUntilContinue() {
        let center = CommandCenter(observeWorkspace: false)
        let session = LiveSession()
        center.modelSession = session
        center.mode = .act
        center.userTookOver()
        XCTAssertNil(center.paused, "Nothing to pause without a task")
        XCTAssertTrue(CommandCenter.isResume("Continue."))
        XCTAssertFalse(CommandCenter.isResume("Continue with the second file"))
    }

    func testPreferences() {
        XCTAssertEqual(CustomInstructions.prompt(""), "")
        XCTAssertTrue(CustomInstructions.prompt("Save to Documents").contains("Save to Documents"))
        XCTAssertEqual(CustomInstructions.clean(String(repeating: "a", count: 9_000)).count, CustomInstructions.limit)
        XCTAssertEqual(ActionSpeed.balanced.scale, 1)
        XCTAssertGreaterThan(ActionSpeed.deliberate.scale, ActionSpeed.fast.scale)
    }
}
#endif
