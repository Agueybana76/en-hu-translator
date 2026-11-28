import Observation
import SwiftUI
import TranslatorCore
import UIKit

@MainActor @Observable
final class TVConversationViewer {
    let room = NearbyRoom(identity: RoomIdentity(name: "Apple TV"))
    let web = WebRoomBridge()
    var errorMessage: String?
    var followsLive = true
    private var foreground = false
    private var webTask: Task<Void, Never>?

    init() {
        room.onLeft = { [weak self] in
            guard let self else { return }
            self.webTask?.cancel()
            self.web.stop()
            self.errorMessage = self.room.notice
            if self.foreground { self.room.browse(name: "Apple TV") }
        }
    }

    func activate() {
        foreground = true
        UIApplication.shared.isIdleTimerDisabled = true
        if room.role == .idle { room.browse(name: "Apple TV") }
    }

    func deactivate() {
        foreground = false
        UIApplication.shared.isIdleTimerDisabled = false
        room.leave()
    }

    func join(_ candidate: DiscoveredRoom, code: String) throws {
        errorMessage = nil
        followsLive = true
        try room.join(candidate, code: code, name: "Apple TV")
    }

    func host() {
        do {
            errorMessage = nil
            followsLive = true
            try room.host(name: "Apple TV", roomName: "Family conversation", translationProviderRequired: true)
            createInvitation()
        } catch { errorMessage = error.localizedDescription }
    }

    func createInvitation() {
        webTask?.cancel()
        webTask = Task { [weak self] in
            guard let self else { return }
            await self.web.start(room: self.room)
        }
    }

    func leave() {
        errorMessage = nil
        room.leave()
    }
}

@main struct FamilyTranslatorTVApp: App {
    @State private var viewer = TVConversationViewer()

    var body: some Scene {
        WindowGroup {
            TVConversationView(viewer: viewer)
                .preferredColorScheme(.dark)
        }
    }
}

struct TVConversationView: View {
    @Bindable var viewer: TVConversationViewer
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedRoom: DiscoveredRoom?
    @State private var code = ""
    @State private var joinError: String?
    @State private var confirmingLeave = false
    @State private var showingInvitation = true

    private var connected: Bool { viewer.room.role.isActive }
    private var captions: [Caption] { viewer.room.timeline.captions.filter { $0.source == .translation } }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            header
            if let error = viewer.errorMessage ?? viewer.room.notice {
                Text(error).font(.system(size: 24)).foregroundStyle(.orange)
            }
            if connected {
                HStack(alignment: .top, spacing: 32) {
                    transcript
                    if viewer.room.role == .hosting && showingInvitation { invitation }
                }
            }
            else { roomPicker }
        }
        .padding(.horizontal, 50)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color("Ink"))
        .background(Color("Canvas"))
        .tint(Color("Accent"))
        .onAppear { viewer.activate() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { viewer.activate() }
            else if phase == .background { viewer.deactivate() }
        }
        .onExitCommand { if connected { confirmingLeave = true } }
        .confirmationDialog(viewer.room.role == .hosting ? "End this conversation for everyone?" : "Leave this conversation?", isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button(viewer.room.role == .hosting ? "End conversation" : "Leave conversation", role: .destructive) { viewer.leave() }
            Button("Keep watching", role: .cancel) { }
        }
        .sheet(item: $selectedRoom) { candidate in codeEntry(for: candidate) }
    }

    private var header: some View {
        HStack(spacing: 28) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 42)).foregroundStyle(Color("Accent"))
            VStack(alignment: .leading, spacing: 8) {
                Text("Family Translator").font(.system(size: 44, weight: .semibold))
                Text(connected ? (viewer.room.room?.name ?? "Shared conversation") : "English ↔ Magyar")
                    .font(.system(size: 24)).foregroundStyle(Color("SecondaryInk"))
            }
            Spacer()
            if connected {
                if viewer.room.role == .hosting {
                    Button(showingInvitation ? "Hide QR" : "Show QR") { showingInvitation.toggle() }
                }
                Button(viewer.followsLive ? "Pause scrolling" : "Follow live") {
                    viewer.followsLive.toggle()
                }
                Button(viewer.room.role == .hosting ? "End room" : "Leave") { confirmingLeave = true }
            }
        }
    }

    private var roomPicker: some View {
        HStack(alignment: .top, spacing: 80) {
            VStack(alignment: .leading, spacing: 24) {
                Text("Your conversation,\non the big screen.")
                    .font(.system(size: 56, weight: .semibold))
                Button("Create conversation") { showingInvitation = true; viewer.host() }
                Text("Create a room here, or join one from an iPhone or Mac.")
                    .font(.system(size: 30)).foregroundStyle(Color("SecondaryInk"))
                Text("The TV displays the captions. A joined iPhone or Mac provides translation. No API key is needed on the TV.")
                    .font(.system(size: 25)).foregroundStyle(Color("SecondaryInk"))
                Text("Keep the devices on the same Wi-Fi.")
                    .font(.system(size: 25)).foregroundStyle(Color("SecondaryInk"))
            }
            .frame(maxWidth: 680, alignment: .leading)
            VStack(alignment: .leading, spacing: 24) {
                Text("Nearby conversations").font(.system(size: 30, weight: .semibold))
                if viewer.room.role == .joining {
                    ProgressView("Joining conversation…")
                    Button("Cancel") { viewer.leave() }
                } else {
                    if viewer.room.discovered.isEmpty {
                        ProgressView("Looking for a host…")
                            .font(.system(size: 25))
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            ForEach(viewer.room.discovered) { candidate in
                                Button {
                                    code = ""
                                    joinError = nil
                                    selectedRoom = candidate
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(candidate.descriptor.name).font(.system(size: 30, weight: .semibold))
                                        Text("Hosted by \(candidate.descriptor.host.name)")
                                            .font(.system(size: 23))
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(16)
                                }
                            }
                        }.padding(14)
                    }
                    Button("Look again") { viewer.room.browse(name: "Apple TV") }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .padding(.top, 45)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        if captions.isEmpty {
                            Text(viewer.room.room?.translationProviderRequired == true && viewer.room.translationProvider == nil ? "Join this room in the iPhone or Mac app, then tap Start translating." : "Waiting for the conversation…")
                                .font(.system(size: 42)).foregroundStyle(Color("SecondaryInk"))
                        }
                        ForEach(captions) { caption in
                            HStack(alignment: .firstTextBaseline, spacing: 24) {
                                Text(caption.language == .english ? "EN" : "HU")
                                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color(caption.language == .english ? "English" : "Hungarian"))
                                    .frame(width: 52, alignment: .leading)
                                VStack(alignment: .leading, spacing: 5) {
                                    if let origin = caption.origin {
                                        Text(origin.name).font(.system(size: 22)).foregroundStyle(Color("SecondaryInk"))
                                    }
                                    Text(caption.text.trimmingCharacters(in: .whitespacesAndNewlines))
                                        .font(.system(size: 42))
                                        .lineSpacing(5)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(28)
                }
                .focusable()
                .background(Color("Panel"), in: RoundedRectangle(cornerRadius: 20))
                .onChange(of: viewer.room.timeline.revision) { _, _ in
                    if viewer.followsLive { reader.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: viewer.followsLive) { _, following in
                    if following { reader.scrollTo("bottom", anchor: .bottom) }
                }
                .onAppear { reader.scrollTo("bottom", anchor: .bottom) }
            }
            HStack {
                Circle().fill(Color("Accent")).frame(width: 10, height: 10)
                Text(viewer.followsLive ? "Following live" : "Scrolling paused")
                Spacer()
                Text("\(viewer.room.participants.count) devices connected")
            }
            .font(.system(size: 23)).foregroundStyle(Color("SecondaryInk"))
        }
    }

    private var invitation: some View {
        VStack(alignment: .center, spacing: 20) {
            Text("Join this conversation").font(.system(size: 30, weight: .semibold))
            if let url = viewer.web.invitationURL, viewer.web.state == .ready {
                RoomQRCodeView(url: url, size: 280)
                Text("Scan to open the app or join on the web.")
                    .font(.system(size: 23)).multilineTextAlignment(.center)
            } else if viewer.web.state == .connecting {
                ProgressView("Preparing invitation…")
            } else {
                Text(viewer.web.errorMessage ?? "Create a QR invitation for phones and browsers.")
                    .font(.system(size: 22)).multilineTextAlignment(.center)
                Button("Create QR invitation") { viewer.createInvitation() }
            }
            if let code = viewer.room.code {
                Text("Nearby room code").font(.system(size: 21)).foregroundStyle(Color("SecondaryInk"))
                Text(NearbyProtocol.displayCode(code)).font(.system(size: 25, weight: .semibold, design: .monospaced))
            }
            Text(viewer.room.translationProvider.map { "\($0.name) provides translation." } ?? "Use the Family Translator app on a phone or Mac with an OpenAI key. Join and tap Start translating. Browser guests can read or use their microphones once translation starts.")
                .font(.system(size: 22)).multilineTextAlignment(.center).foregroundStyle(Color("SecondaryInk"))
        }
        .padding(24)
        .frame(width: 410)
        .background(Color("Panel"), in: RoundedRectangle(cornerRadius: 20))
    }

    private func codeEntry(for candidate: DiscoveredRoom) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            Text(candidate.descriptor.name)
                .font(.system(size: 40, weight: .semibold))
            Text("Enter the room code shown on the host device.")
                .font(.system(size: 28))
            SecureField("Room code", text: $code)
                .autocorrectionDisabled()
                .onSubmit { joinRoom(candidate) }
            if let joinError { Text(joinError).foregroundStyle(.orange) }
            HStack(spacing: 40) {
                Button("Join conversation") { joinRoom(candidate) }.disabled(code.isEmpty)
                Button("Cancel") { selectedRoom = nil }
            }
        }
        .padding(70)
        .frame(maxWidth: 1_050)
    }

    private func joinRoom(_ candidate: DiscoveredRoom) {
        do {
            try viewer.join(candidate, code: code)
            code = ""
            selectedRoom = nil
        } catch { joinError = error.localizedDescription }
    }
}
