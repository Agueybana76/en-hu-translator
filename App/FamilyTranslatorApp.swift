import SwiftUI

@main
struct FamilyTranslatorApp: App {
    @State private var session = SessionController()

    var body: some Scene {
        WindowGroup {
            TranslatorView(session: session)
                .onOpenURL { session.openInvitation($0) }
                #if os(macOS)
                .frame(minWidth: 620, minHeight: 560)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1_060, height: 780)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandGroup(after: .appSettings) {
                Button("Translator Settings…") { session.showingSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Conversation") {
                Button(session.displayState.isRunning ? "Stop Listening" : "Start Listening") {
                    if session.displayState.isRunning { session.stop() } else { session.start() }
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(session.displayState == .stopping || session.isDemo)
            }
        }
        #endif
    }
}
