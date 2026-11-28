import SwiftUI
import TranslatorCore

struct SettingsView: View {
    @Bindable var session: SessionController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("captionScale") private var captionScale = 1.0
    @AppStorage("showOriginal") private var showOriginal = false
    @ScaledMetric(relativeTo: .body) private var captionSize = 20.0
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("OpenAI API key", text: $key)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .disabled(!session.canEditKey)
                    Link(destination: URL(string: "https://platform.openai.com/api-keys")!) {
                        Label("Get an OpenAI API key", systemImage: "arrow.up.right.square")
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                } header: {
                    Text("Your connection")
                } footer: {
                    Text("Your key is saved in this device's Keychain and sent only to OpenAI. It is needed to listen solo or provide translation for a shared room, including a TV room. Guests can read and use their microphones without a key when another device provides translation. Stop providing translation before changing the key.")
                }

                Section("Reading") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Text size")
                            Spacer()
                            Text("\(Int(captionScale * 100))%")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $captionScale, in: 0.8...1.8, step: 0.1)
                            .accessibilityLabel("Caption text size")
                        Text("Hello! · Sziasztok!")
                            .font(.system(size: captionSize * captionScale))
                    }
                    Toggle("Show original speech too", isOn: $showOriginal)
                }

                Section("How it works") {
                    Label("Hungarian ↔ English, automatically", systemImage: "arrow.left.arrow.right")
                    Label("Silent captions using \(LiveProtocol.model)", systemImage: "text.bubble")
                    Label("The screen stays awake while listening", systemImage: "sun.max")
                    Text("Place the device where it can hear everyone. Speak naturally, ideally one person at a time. Keep this app open on iPhone and iPad.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section {
                    Text("Audio streams to OpenAI while listening. In a nearby room, audio goes through the host device and the transcript is shared with everyone in the room. Your API key is never shared with guests. This app does not save audio or conversations to disk.")
                    Text("GPT-Live generates speech and captions together. The app discards the speech and never plays it. API usage is billed while the session runs, including quiet periods. Tap Stop when you are finished.")
                    Link("OpenAI API pricing", destination: URL(string: "https://developers.openai.com/api/docs/pricing#live-session-duration")!)
                } header: {
                    Text("Privacy & usage")
                }
                .font(.footnote)
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { key = ""; dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }.fontWeight(.semibold)
                }
            }
        }
        .tint(Palette.accent)
        .onAppear { key = session.savedKey() }
        #if os(macOS)
        .frame(width: 520, height: 660)
        #endif
    }

    private func save() {
        do {
            if session.canEditKey { try session.saveKey(key) }
            key = ""
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
