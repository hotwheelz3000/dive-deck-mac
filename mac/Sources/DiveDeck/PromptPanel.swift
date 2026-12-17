import AppKit
import SwiftUI

struct UserPrompt: Equatable {
    let title: String
    let detail: String
    var accept = "Allow"
    var decline = "Cancel"
    /// No answer counts as a refusal.
    var timeout: Duration? = .seconds(60)
}

/// A small panel that only a real click can answer. It never takes keyboard
/// focus, so a stray Return cannot approve anything.
@MainActor
final class PromptPanel {
    static let shared = PromptPanel()
    private var panel: NSPanel?
    private var waiting: (id: UUID, reply: CheckedContinuation<Bool, Never>)?
    private var expiry: Task<Void, Never>?

    func ask(_ prompt: UserPrompt) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (reply: CheckedContinuation<Bool, Never>) in
                guard !Task.isCancelled else { reply.resume(returning: false); return }
                if let previous = waiting?.id { answer(previous, false) }
                waiting = (id, reply)
                show(prompt, id: id)
                if let timeout = prompt.timeout {
                    expiry = Task { [weak self] in
                        do { try await Task.sleep(for: timeout) } catch { return }
                        self?.answer(id, false)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.answer(id, false) }
        }
    }

    private func answer(_ id: UUID, _ accepted: Bool) {
        guard let current = waiting, current.id == id else { return }
        waiting = nil
        expiry?.cancel()
        expiry = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        current.reply.resume(returning: accepted)
    }

    private func show(_ prompt: UserPrompt, id: UUID) {
        let host = PromptHost(rootView: PromptView(prompt: prompt) { [weak self] in self?.answer(id, $0) })
        let size = host.fittingSize
        let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let window = NSPanel(contentRect: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                                 width: size.width, height: size.height),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Dive Deck · " + prompt.title
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .statusBar
        window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = host
        panel = window
        window.orderFrontRegardless()
    }
}

private final class PromptHost: NSHostingView<PromptView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct PromptView: View {
    let prompt: UserPrompt
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(prompt.title, systemImage: "hand.raised.fill").font(.headline)
            Text(verbatim: prompt.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(prompt.decline) { answer(false) }
                Button(prompt.accept) { answer(true) }.buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 340, alignment: .leading)
        .padding(18)
        .background(Color(red: 0.065, green: 0.098, blue: 0.12), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.2)))
        .tint(Color(red: 0.20, green: 0.60, blue: 0.46))
        .preferredColorScheme(.dark)
    }
}
