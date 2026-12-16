import AppKit
import Combine
import QuartzCore
import SwiftUI

extension VoiceSession {
    func compactPanel(_ inputs: InputController) -> Bool {
        if waitingPhrases > 0 { return false }
        // When the HUD already owns progress and cancellation, the mic
        // remains a compact control unless new dictation needs room.
        if hudShowsTask && transcript.isEmpty && errorMessage == nil { return true }
        if inputs.voiceStatus == .off { return taskStatus.isEmpty && response.isEmpty }
        guard [.starting, .listening].contains(inputs.voiceStatus) else { return false }
        return taskStatus.isEmpty && transcript.isEmpty && response.isEmpty
    }

    func panelCaption(_ inputs: InputController) -> String {
        if let errorMessage { return errorMessage }
        if isActive && !transcript.isEmpty {
            return "Heard “" + transcript + "”"
        }
        if waitingPhrases > 0 {
            return "\(waitingPhrases) pending · " + (taskStatus.isEmpty ? "Checking your update…" : taskStatus)
        }
        if !taskStatus.isEmpty { return taskStatus }
        if [.working, .following].contains(inputs.voiceStatus) { return "Planning your request…" }
        if !response.isEmpty { return response }
        return inputs.voiceHint
    }
}

/// Use natural line wrapping first. Very long passages stay available in a
/// bounded scroll view, with live dictation following the newest words.
struct TranscriptText: View {
    let text: String
    var followSpeech = false
    var limit: CGFloat = 84

    private var passage: some View {
        Text(verbatim: text)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            passage
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    passage.padding(.trailing, 10).id("passage")
                }
                .defaultScrollAnchor(followSpeech ? .bottom : .top)
                .onChange(of: text) { _, _ in
                    reader.scrollTo("passage", anchor: followSpeech ? .bottom : .top)
                }
            }
        }
        .frame(maxHeight: limit, alignment: .leading)
    }
}

/// A background app can keep keyboard focus while the user dictates.
@MainActor
final class VoicePanel {
    private var panel: NSPanel?
    var isVisible: Bool { panel?.isVisible == true }
    private var layoutUpdates: AnyCancellable?

    private static func avoidingHUD(_ frame: NSRect, in area: NSRect) -> NSRect {
        for hud in NSApp.windows where hud is NSPanel && hud.isVisible && hud.title == "Dive Deck" {
            guard frame.intersects(hud.frame.insetBy(dx: -10, dy: -10)) else { continue }
            let below = hud.frame.minY - frame.height - 10
            let above = hud.frame.maxY + 10
            let y = below >= area.minY ? below : min(above, area.maxY - frame.height)
            return frame.offsetBy(dx: 0, dy: y - frame.minY)
        }
        return frame
    }

    static func size(for voice: VoiceSession, inputs: InputController, in area: NSRect) -> CGSize {
        let width = max(1, area.width - 24)
        if voice.compactPanel(inputs) { return CGSize(width: min(354, width), height: 56) }
        let expanded = min(552, width)
        // Allow space for the action button and outer insets beside the text.
        let bounds = (voice.panelCaption(inputs) as NSString).boundingRect(
            with: NSSize(width: max(1, expanded - 150), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 15)])
        let maximumHeight = min(300, area.height * 0.42)
        let height = min(maximumHeight, max(112, 74 + ceil(bounds.height)))
        return CGSize(width: expanded, height: height)
    }

    func show(voice: VoiceSession, inputs: InputController) {
        guard panel == nil, let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let size = Self.size(for: voice, inputs: inputs, in: area)
        let top = NSRect(x: (area.midX - size.width / 2).rounded(), y: area.maxY - size.height - 12,
                         width: size.width, height: size.height)
        let frame = Self.avoidingHUD(top, in: area)

        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Dive Deck Voice"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.level = .floating
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 21
        glass.layer?.masksToBounds = true
        window.contentView = glass
        let host = VoiceHost(rootView: ListeningView(voice: voice, inputs: inputs))
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        panel = window
        // The capture HUD can appear, expand or move while dictating.
        layoutUpdates = NotificationCenter.default.publisher(for: NSApplication.didUpdateNotification,
                                                              object: NSApp)
            .sink { [weak window, weak voice, weak inputs] _ in
                guard let window, let voice, let inputs, window.alphaValue == 1, let screen = window.screen else { return }
                let area = screen.visibleFrame
                let size = Self.size(for: voice, inputs: inputs, in: area)
                // Keep the top edge steady as the transcript appears, even after a drag.
                var frame = window.frame
                if frame.size != size {
                    frame = NSRect(x: min(area.maxX - size.width, max(area.minX, frame.midX - size.width / 2)),
                                   y: max(area.minY, frame.maxY - size.height),
                                   width: size.width, height: size.height)
                }
                let newFrame = Self.avoidingHUD(frame, in: area)
                if newFrame != window.frame { window.setFrame(newFrame, display: true) }
            }

        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            window.alphaValue = 0
            window.setFrame(frame.offsetBy(dx: 0, dy: 7), display: false)
        }
        window.orderFrontRegardless()
        if animate {
            NSAnimationContext.runAnimationGroup { animation in
                animation.duration = 0.19
                animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
                window.animator().setFrame(frame, display: true)
            }
        }
    }

    func hide() {
        guard let window = panel else { return }
        layoutUpdates = nil
        panel = nil
        window.ignoresMouseEvents = true
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            Self.dismiss(window)
            return
        }
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0.14
            animation.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
            window.animator().setFrame(window.frame.offsetBy(dx: 0, dy: 5), display: true)
        } completionHandler: {
            Task { @MainActor in Self.dismiss(window) }
        }
    }

    private static func dismiss(_ window: NSPanel) {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
}

private final class VoiceHost: NSHostingView<ListeningView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
}

@MainActor
struct ListeningView: View {
    @ObservedObject var voice: VoiceSession
    @ObservedObject var inputs: InputController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var muted: Bool { !inputs.microphone && voice.errorMessage == nil }
    private var mint: Color {
        muted ? Color(red: 1, green: 0.39, blue: 0.41) : Color(red: 0.39, green: 0.99, blue: 0.75)
    }
    private let ink = Color(red: 0.03, green: 0.07, blue: 0.075)

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                meter
                Button {
                    if inputs.microphone { voice.onStop?() }
                    else { inputs.setMicrophone(true) }
                } label: {
                    Label(inputs.microphone ? "Mute" : "Unmute",
                          systemImage: inputs.microphone ? "mic.slash.fill" : "mic.fill")
                        .frame(width: 88, height: 30)
                        .foregroundStyle(muted ? ink : Color.white)
                        .background(muted ? mint : .white.opacity(0.12), in: Capsule())
                }
                .accessibilityLabel(inputs.microphone ? "Mute microphone" : "Unmute microphone")
                .help(inputs.microphone ? "Mute the microphone. The current task keeps running." : "Resume listening")
            }
            if !voice.compactPanel(inputs) {
                HStack(spacing: 12) {
                    let reply = !voice.response.isEmpty && voice.transcript.isEmpty && voice.errorMessage == nil &&
                        voice.taskStatus.isEmpty && ![.working, .following].contains(inputs.voiceStatus)
                    if reply {
                        Image(systemName: "arrow.turn.down.right")
                            .foregroundStyle(mint)
                            .accessibilityLabel("Last response")
                    }
                    TranscriptText(text: voice.panelCaption(inputs),
                                   followSpeech: !voice.transcript.isEmpty,
                                   limit: .infinity)
                        .font(.system(size: 15))
                        .foregroundStyle(voice.errorMessage == nil ? Color.white : .orange)
                        .opacity(!reply && voice.transcript.isEmpty && voice.errorMessage == nil ? 0.7 : 1)
                    if inputs.canFinish {
                        Button { inputs.finishUtterance() } label: {
                            Text("Finish")
                                .foregroundStyle(ink)
                                .frame(width: 78, height: 30)
                                .background(mint, in: Capsule())
                        }
                        .accessibilityLabel("Finish listening and submit the command")
                        .help("Pause to finish automatically, or click to request the final transcript now")
                    } else if !voice.taskStatus.isEmpty || inputs.voiceStatus == .following || inputs.voiceStatus == .working {
                        Button("Cancel task") { voice.onCancelTask?() }
                            .foregroundStyle(mint).frame(width: 88, height: 30)
                            .help(muted ? "Stop this task and queued requests" : "You can also say “stop”")
                    } else if inputs.canListenNow && inputs.voiceStatus != .listening {
                        Button("Listen now") { inputs.listenNow() }
                            .foregroundStyle(ink).frame(width: 90, height: 30)
                            .background(mint, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 17).padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ink.opacity(reduceTransparency ? 1 : 0.82))
        .background(LinearGradient(colors: [mint.opacity(0.30), .clear], startPoint: .topLeading,
                                   endPoint: .bottomTrailing))
        .overlay {
            RoundedRectangle(cornerRadius: 21)
                .strokeBorder(mint.opacity(0.65), lineWidth: 1.2)
                .shadow(color: mint.opacity(0.32), radius: 5)
        }
        .environment(\.colorScheme, .dark)
    }

    private var meter: some View {
        let listening = voice.isReceivingAudio
        let level = listening ? min(1, max(0, voice.level)) : 0
        return TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !listening)) { clock in
            let t = reduceMotion || !listening ? 0 : clock.date.timeIntervalSinceReferenceDate
            let pulse = 0.5 + 0.5 * sin(t * 3.8)
            HStack(spacing: 10) {
                Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(mint)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(mint.opacity(0.13)))
                    .overlay(Circle().stroke(mint.opacity(0.23 + pulse * 0.32)))
                    .shadow(color: mint.opacity(0.22 + pulse * 0.3), radius: 5)
                    .accessibilityHidden(true)
                Text(muted ? "Muted" : inputs.voiceStatus.rawValue)
                    .foregroundStyle(muted ? mint : Color.white)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .layoutPriority(1)
                if !voice.modeName.isEmpty {
                    Text(voice.modeName)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(mint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(mint.opacity(0.12), in: Capsule())
                        .fixedSize()
                }
                waveform(level: level, time: t)
            }
        }
        .frame(height: 38)
    }

    // The curves are a visual meter. Their amplitude comes only from the live input.
    private func waveform(level: Double, time: Double) -> some View {
        let amplitude = CGFloat(sqrt(level))
        let color = mint
        return Canvas { context, size in
            let center = size.height / 2
            for layer in 0..<3 {
                var path = Path()
                let offset = Double(layer) * 1.7
                for step in 0...96 {
                    let x = Double(step) / 96
                    let envelope = sin(.pi * x)
                    let wave = sin(19 * x - time * 5 + offset)
                    let overtone = sin(39 * x + time * 4 + offset)
                    let displacement = CGFloat(envelope * (0.72 * wave + 0.28 * overtone))
                    let point = CGPoint(x: CGFloat(x) * size.width,
                                        y: center + center * amplitude * displacement)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                let stroke = layer == 0 ? color : color.opacity(0.32)
                context.stroke(path, with: .color(stroke), lineWidth: layer == 0 ? 2 : 1.25)
            }
        }
        .frame(height: 36)
        .shadow(color: mint.opacity(0.48), radius: 4)
        .accessibilityHidden(true)
    }
}
