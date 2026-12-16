import Foundation
import SwiftUI

struct DecisionModelSettings: View {
    @ObservedObject var session: LiveSession
    @ObservedObject var commands: CommandCenter
    @State var expanded = false
    @State private var result = ""
    @State private var failed = false
    @State private var check: Task<Void, Never>?

    private var enabled: Bool { session.decisions.enabled == true }
    private var source: DecisionService { session.decisions.source }
    private var model: String? { session.decisions.modelID(for: session.model) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DisclosureGroup(isExpanded: $expanded) {
                    configuration.padding(.top, 10)
                } label: {
                    Label("Decision model · Jev", systemImage: "arrow.triangle.branch").font(.headline)
                    Text(enabled ? model ?? "Enter a model ID" : "Off")
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Toggle("Use decision model", isOn: Binding(get: { enabled }, set: {
                    session.decisions.enabled = $0
                    if $0 { expanded = true }
                }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .accessibilityLabel("Use decision model")
                Button(check == nil ? "Test decision" : "Testing…") { test() }
                    .disabled(model == nil || check != nil || commands.busy)
                    .help("Send a simulated blocked step with no screen or conversation content")
            }
            .disabled(commands.busy)
            if !result.isEmpty {
                Label(result, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(failed ? Color.orange : Color.mint)
                    .font(.callout).textSelection(.enabled)
            }
        }
        .onChange(of: session.decisions) { reset() }
        .onChange(of: session.decisionKey) { reset() }
        .onChange(of: session.baseURL) { reset() }
        .onChange(of: session.model) { reset() }
        .onChange(of: session.apiKey) { reset() }
        .onDisappear { reset() }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Decision connection", selection: Binding(get: { source }, set: session.selectDecisionService)) {
                ForEach(DecisionService.allCases.filter { $0 != .shared || session.provider.customServer }, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
            if source == .separate {
                TextField("Decision server base URL", text: Binding(get: { session.decisions.gateway ?? "" },
                                                                    set: { session.decisions.gateway = $0 }))
                    .help("HTTPS base URL including the version path. Dive Deck calls /decisions.")
            }
            HStack {
                TextField("Decision model ID", text: $session.decisions.model)
                    .accessibilityLabel("Decision model ID")
                Button("Use default ID") { session.decisions.model = source.defaultID }
                if source != .shared {
                    SecureField("Jev API key", text: Binding(get: { session.decisionKey }, set: session.editDecisionKey))
                        .accessibilityLabel("Jev API key")
                        .onSubmit { session.flushDecisionKey() }
                        .disabled(session.decisions.keyScope == nil)
                        .help("Saved in Keychain for this decision endpoint only.")
                    if !session.decisionKey.isEmpty {
                        Button("Forget Jev key") { session.editDecisionKey(""); session.flushDecisionKey() }
                    }
                }
            }
            if source != .shared, !session.decisionKeyStatus.isEmpty {
                Label(session.decisionKeyStatus, systemImage: session.decisionKeyError ? "exclamationmark.triangle" : "key")
                    .font(.caption).foregroundStyle(session.decisionKeyError ? Color.orange : .secondary)
            }
            Group {
                if source == .shared {
                    Text("Uses /decisions on your task server with its saved API key.")
                } else if source == .typeSafe {
                    Text("Uses api.typesafe.ai/v1/systemone with a separate TypeSafe API key. Provider charges may apply.")
                } else {
                    Text("Uses /decisions on a separate gateway. Enter its own key if required. Remote connections require HTTPS.")
                }
                Text("Jev receives the problem type and status flags. It can suggest waiting, inspecting or replanning. Your task model chooses the next action.")
            }
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }.textFieldStyle(.roundedBorder)
    }

    private func reset() {
        check?.cancel()
        check = nil
        result = ""
    }

    private func test() {
        reset()
        check = Task { @MainActor in
            let network = URLSession(configuration: .ephemeral)
            defer { network.invalidateAndCancel() }
            let start = ProcessInfo.processInfo.systemUptime
            do {
                let connection = try session.decisionConnection()
                let signal = RecoveryEvidence(issue: .blocked, partialMap: false, hasImage: false, retried: false)
                let route = try await connection.route(signal, session: network)
                guard !Task.isCancelled else { return }
                let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                failed = false
                result = "Connected · \(ms) ms · Simulated blocked step → \(route.rawValue)"
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                result = error.localizedDescription
            }
            session.log.record(failed ? .error : .decision, "Decision model test", (model ?? "") + " · " + result)
            check = nil
        }
    }
}
