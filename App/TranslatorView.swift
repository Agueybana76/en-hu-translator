import SwiftUI
import TranslatorCore

enum Palette {
    static let canvas = Color("Canvas")
    static let panel = Color("Panel")
    static let ink = Color("Ink")
    static let secondary = Color("SecondaryInk")
    static let accent = Color("Accent")
    static let english = Color("English")
    static let hungarian = Color("Hungarian")
    static let divider = Color("Divider")
}

struct TranslatorView: View {
    @Bindable var session: SessionController
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("captionScale") private var captionScale = 1.0
    @AppStorage("showOriginal") private var showOriginal = false
    @State private var confirmingClear = false
    @State private var copied = false

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 680
            VStack(spacing: 8) {
                header
                if let error = session.displayError {
                    message(error, isError: true)
                } else if let notice = session.displayNotice {
                    message(notice, isError: false)
                } else if session.needsTranslationSetup && session.displayState == .idle {
                    message(session.hasAPIKey ? "The TV is waiting for translation. Tap Start translating to use this device's saved OpenAI key." : "The TV is waiting for translation. Set up an OpenAI key on this device to get started.", isError: false)
                }
                ConversationTranscript(
                    captions: visibleCaptions, revision: session.displayTimeline.revision,
                    isListening: session.displayState == .listening,
                    captionScale: captionScale, followLive: $session.followLive
                )
                controls
            }
            .padding(.horizontal, wide ? 18 : 12)
            .padding(.vertical, wide ? 12 : 8)
            .frame(maxWidth: 1_500)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.canvas)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .sheet(isPresented: $session.showingSettings) {
            SettingsView(session: session)
        }
        .sheet(isPresented: $session.showingNearby) {
            NearbyRoomView(session: session)
        }
        .confirmationDialog("Clear this conversation?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear Conversation", role: .destructive) { session.clear() }
        } message: {
            Text(session.nearby.room.role == .hosting ? "The shared transcript will be cleared on every device. Listening will continue." : "The text on this device will be removed. Listening will continue if it is on.")
        }
        .onChange(of: scenePhase) { _, phase in
            #if os(iOS)
            if phase == .background { session.enteredBackground() }
            #endif
        }
        .onDisappear { session.stopAll() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Family Translator")
                    .font(.system(size: 17, weight: .semibold))
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                Text(session.nearby.room.role.isActive ? "\(session.nearby.room.participants.count) devices · \(session.nearby.room.room?.name ?? "Nearby")" : "English ↔ Magyar")
                    .font(.caption2)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Menu {
                Toggle("Follow Live Transcript", isOn: $session.followLive)
                Button(copied ? "Copied" : "Copy Conversation", systemImage: "doc.on.doc") { copyConversation() }
                    .disabled(visibleCaptions.isEmpty)
                Button("Clear Conversation", systemImage: "trash", role: .destructive) { confirmingClear = true }
                    .disabled(session.displayTimeline.captions.isEmpty || !session.canClearConversation)
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Conversation options")
            Button { session.showingNearby = true } label: {
                Image(systemName: session.nearby.room.role.isActive ? "person.2.fill" : "person.2")
                    .foregroundStyle(session.nearby.room.role.isActive ? Palette.accent : Palette.ink)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Nearby conversation")
            Button { session.showingSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    private var visibleCaptions: [Caption] {
        session.displayTimeline.captions.filter { showOriginal || $0.source == .translation }
    }

    private var controls: some View {
        VStack(spacing: 3) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle().fill(session.displayState == .listening ? Palette.accent : Palette.secondary.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(session.nearby.room.role.isActive && session.displayState == .idle ? "Reading shared transcript" : session.displayState.title)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if session.displayState != .idle && session.displayState != .listening {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    if session.displayState == .listening {
                        HStack(spacing: 8) {
                            LevelMeter(level: session.displayMicrophoneLevel)
                                .frame(width: 30, height: 12)
                            if let started = session.displayStartedAt {
                                Text(started, style: .timer)
                                    .font(.caption2.monospacedDigit())
                                    .fixedSize()
                                    .accessibilityLabel("Time listening")
                            }
                        }
                        .foregroundStyle(Palette.secondary)
                    } else {
                        Text("Audio playback off")
                            .font(.caption2)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    if session.displayState.isRunning { session.stop() } else { session.start() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: session.displayState.isRunning ? "stop.fill" : "mic.fill")
                        Text(session.displayState.isRunning ? "Stop" : session.startButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .foregroundStyle(session.displayState.isRunning ? Color.white : Color("ButtonInk"))
                    .background(session.displayState.isRunning ? Color(red: 0.66, green: 0.24, blue: 0.23) : Palette.accent,
                                in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(session.displayState == .stopping || session.isDemo)
                .opacity(session.displayState == .stopping || session.isDemo ? 0.55 : 1)
                .accessibilityHint("Listens to both Hungarian and English. Translations appear as text.")
            }
            Text(session.displayTimeline.trimmed
                 ? "Showing recent captions · Copy the conversation to keep it"
                 : "Audio goes to OpenAI while listening")
                .font(.system(size: 10))
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func message(_ text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle" : "info.circle")
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                session.dismissMessage()
            } label: {
                Image(systemName: "xmark").font(.caption2).padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .foregroundStyle(isError ? Color(red: 0.7, green: 0.25, blue: 0.2) : Palette.secondary)
        .padding(8)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 8))
    }

    private func copyConversation() {
        let text = visibleCaptions.map {
            "[\($0.origin.map { $0.name + " · " } ?? "")\($0.language == .english ? "EN" : "HU")\($0.source == .original ? " · original" : "")] \($0.text.trimmingCharacters(in: .whitespacesAndNewlines))"
        }.joined(separator: "\n\n")
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        copied = true
    }
}

private struct ConversationTranscript: View {
    let captions: [Caption]
    let revision: Int
    let isListening: Bool
    let captionScale: Double
    @Binding var followLive: Bool
    @ScaledMetric(relativeTo: .body) private var captionSize = 20.0

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if captions.isEmpty { emptyState }
                    ForEach(captions) { caption in transcriptLine(caption) }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(12)
            }
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                if !captions.isEmpty { followLive = false }
            })
            .onChange(of: revision) { _, _ in
                if followLive { reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: captions.count) { _, _ in
                if followLive { reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: captionScale) { _, _ in
                if followLive { reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: followLive) { _, following in
                if following { withAnimation { reader.scrollTo("bottom", anchor: .bottom) } }
            }
            .onAppear { if followLive { reader.scrollTo("bottom", anchor: .bottom) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.divider, lineWidth: 1))
        .overlay(alignment: .bottomTrailing) {
            if !followLive {
                Button { followLive = true } label: {
                    Label("Follow live", systemImage: "arrow.down.to.line")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .padding(10)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conversation transcript")
    }

    private func transcriptLine(_ caption: Caption) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(caption.language == .english ? "EN" : "HU")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(caption.language == .english ? Palette.english : Palette.hungarian)
                .frame(width: 22, alignment: .leading)
                .accessibilityLabel(caption.language.title)
            if caption.source == .original {
                Image(systemName: "waveform")
                    .font(.system(size: 9))
                    .foregroundStyle(Palette.secondary)
                    .accessibilityLabel("Original speech")
            }
            VStack(alignment: .leading, spacing: 2) {
                if let origin = caption.origin {
                    Text(origin.name)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                        .accessibilityLabel("From \(origin.name)'s microphone")
                }
                Text(caption.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: captionSize * captionScale))
                    .foregroundStyle(caption.source == .translation ? Palette.ink : Palette.secondary)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isListening ? "Listening…" : "Your conversation will appear here.")
                .font(.system(size: captionSize * captionScale))
            Text("Hungarian and English translations, in one continuous transcript.")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
    }
}

private struct LevelMeter: View {
    let level: Float
    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<5) { index in
                Capsule()
                    .fill(Palette.accent.opacity(Float(index) / 5 < level ? 1 : 0.2))
                    .frame(width: 3, height: CGFloat(4 + (2 - abs(index - 2)) * 4))
            }
        }
        .animation(.easeOut(duration: 0.1), value: level)
        .accessibilityLabel(level > 0.15 ? "Microphone is picking up sound" : "Microphone is quiet")
    }
}
