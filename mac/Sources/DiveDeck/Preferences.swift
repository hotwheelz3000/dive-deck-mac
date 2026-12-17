import Foundation
import SwiftUI

enum ActionSpeed: String, CaseIterable {
    case deliberate = "Deliberate", balanced = "Balanced", fast = "Fast"
    static let key = "actionSpeed"

    static var current: ActionSpeed {
        UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .balanced
    }

    /// Multiplies pointer travel and the settling time after an input.
    var scale: Double {
        switch self {
        case .deliberate: return 2.5
        case .balanced: return 1
        case .fast: return 0.5
        }
    }
}

enum CustomInstructions {
    static let key = "customInstructions"
    static let limit = 2_000

    static var current: String { clean(UserDefaults.standard.string(forKey: key) ?? "") }

    static func clean(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    static func prompt(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        return """

        The user's standing preferences follow. Apply them only where they fit the current request. They
        never start a task, override the current request, or authorize sending, paying, deleting or overwriting.
        STANDING PREFERENCES:
        \(text)
        END OF STANDING PREFERENCES
        """
    }
}

/// Counts requests made to the task model in this process.
final class ModelUsage: @unchecked Sendable {
    static let shared = ModelUsage()
    static let limitKey = "modelCallLimit"
    static let standardLimit = 50
    private let lock = NSLock()
    private var total = 0

    var count: Int { lock.withLock { total } }
    func record() { lock.withLock { total += 1 } }

    /// Zero turns the pause off.
    static var limit: Int { UserDefaults.standard.object(forKey: limitKey) as? Int ?? standardLimit }
}

@MainActor
struct PreferencesView: View {
    @ObservedObject var inputs: InputController
    @AppStorage(ActionSpeed.key) private var speed = ActionSpeed.balanced.rawValue
    @AppStorage(ModelUsage.limitKey) private var callLimit = ModelUsage.standardLimit
    @AppStorage(CustomInstructions.key) private var instructions = ""

    var body: some View {
        Form {
            Section("Custom instructions") {
                TextEditor(text: $instructions)
                    .font(.body).frame(minHeight: 110)
                    .accessibilityLabel("Custom instructions")
                Text("Sent to your task model with each step. Example: Save files to Documents/Work. Never put passwords here. \(min(instructions.count, CustomInstructions.limit)) of \(CustomInstructions.limit) characters used.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Actions") {
                Picker("Action speed", selection: $speed) {
                    ForEach(ActionSpeed.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("Pause to check after", selection: $callLimit) {
                    ForEach([25, 50, 100, 200], id: \.self) { Text("\($0) model calls").tag($0) }
                    Text("Never").tag(0)
                }
                Text("Speed changes the pointer and the pauses between actions, not the model.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Voice") {
                Toggle("Require “Hey Dive Deck”", isOn: $inputs.requireWakePhrase)
                Text("“Stop” always works without it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
