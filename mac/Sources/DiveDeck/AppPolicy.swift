import AppKit

/// Enforced in code, so neither the model nor text on a page can talk past it.
enum AppPolicy {
    private static let shells: Set<String> = [
        "terminal", "iterm", "iterm2", "warp", "kitty", "alacritty", "ghostty", "hyper", "wezterm", "tabby", "rio",
        "scripteditor", "applescripteditor", "automator", "shortcuts", "hammerspoon", "xquartz"
    ]
    private static let shellBundles = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.", "net.kovidgoyal.kitty", "org.alacritty",
        "io.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper", "com.github.wez.wezterm", "org.tabby",
        "com.raphaelamorim.rio", "com.apple.scripteditor2", "com.apple.automator", "com.apple.shortcuts",
        "org.hammerspoon.", "org.xquartz."
    ]

    static func reason(name: String, bundle: String = "") -> String? {
        let plain = name.lowercased().replacingOccurrences(of: ".app", with: "").filter { $0.isLetter || $0.isNumber }
        let id = bundle.lowercased()
        if shells.contains(plain) || shellBundles.contains(where: id.hasPrefix) {
            return "\(name) can run commands, so Dive Deck won’t open or control it."
        }
        if ["systemsettings", "systempreferences"].contains(plain) || id == "com.apple.systempreferences" {
            return "System Settings is off limits. Change it yourself."
        }
        if WindowBehind.restricted(name: name, bundle: bundle) || plain.hasPrefix("enpass") {
            return "\(name) is protected, so Dive Deck won’t open or control it."
        }
        return nil
    }

    @MainActor
    static func reason(for app: NSRunningApplication?) -> String? {
        guard let app else { return nil }
        return reason(name: app.localizedName ?? "This app", bundle: app.bundleIdentifier ?? "")
    }
}

/// Decides which inputs need a click from the person at the Mac. The planner
/// never sees this result and has no way to answer it.
enum ActionRisk {
    enum Verdict: Equatable {
        case allow
        case ask(String)
        case refuse(String)
    }

    private static let presses: Set<String> = ["AXPress", "AXConfirm", "AXPick", "click", "doubleClick"]
    private static let editors: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
    private static let words = #"(?i)\b(delete|erase|trash|bin|remove|discard|wipe|destroy|reset|uninstall|buy|purchase|place (your )?order|order now|check ?out|pay|payment|subscribe|unsubscribe|donate|transfer|withdraw|send|sent|post|publish|share|submit|tweet|reply|comment|confirm|approve|authori[sz]e|allow|accept|agree|install|sign out|log out|shut down|restart|replace|overwrite|clear history|don.t save)\b"#

    static func isRisky(_ label: String) -> Bool {
        label.range(of: words, options: .regularExpression) != nil
    }

    static func review(_ step: MacStep, nodes: [(info: ControlInfo, frame: CGRect)], app: String,
                       point: CGPoint? = nil, afterSearch: Bool = false) -> Verdict {
        switch step.action {
        case "openApp":
            return AppPolicy.reason(name: step.value).map(Verdict.refuse) ?? .allow
        case "shortcut":
            return shortcut(step.value, app: app, afterSearch: afterSearch)
        case "dragPoint":
            return .ask("Drag something in \(app). Dive Deck can’t read what it would move.")
        case "clickPoint":
            // Use the innermost control at that spot. A labeled row must not
            // vouch for an unlabeled icon inside it.
            let hit = point.flatMap { spot in
                nodes.filter { item in
                    item.frame.contains(spot) && !presses.isDisjoint(with: item.info.actions)
                }.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            }
            guard let hit else { return .ask("Click a spot in \(app) that has no readable label.") }
            return control(hit.info, app: app)
        case let action where presses.contains(action):
            guard let id = step.id, nodes.indices.contains(id) else { return .ask("Press an unknown control in \(app).") }
            return control(nodes[id].info, app: app)
        default:
            return .allow
        }
    }

    private static func control(_ item: ControlInfo, app: String) -> Verdict {
        let label = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
        if editors.contains(item.role) { return .allow }
        guard !label.isEmpty else { return .ask("Click a control in \(app) that has no readable label.") }
        // Headlines often contain these words. Following a long link is navigation.
        if item.role == "AXLink", label.split(separator: " ").count > 5 { return .allow }
        return isRisky(label) ? .ask("Press “\(label.prefix(120))” in \(app).") : .allow
    }

    private static func shortcut(_ value: String, app: String, afterSearch: Bool) -> Verdict {
        let parts = value.lowercased().components(separatedBy: "+")
        let key = parts.last ?? "", held = Set(parts.dropLast())
        if key == "space", held.contains("cmd") {
            return .refuse("Spotlight can open blocked apps, so Dive Deck won’t use it.")
        }
        // Return sends in most chat and mail apps. A search is the exception.
        if key == "return" { return afterSearch && held.isEmpty ? .allow : .ask("Press Return in \(app). This can send or submit.") }
        let risky = key == "delete" || (key == "space" && held.isEmpty) ||
            (key == "d" && held == ["cmd", "shift"]) || (key == "q" && held.contains("cmd") && held.count > 1)
        return risky ? .ask("Press \(value) in \(app).") : .allow
    }
}
