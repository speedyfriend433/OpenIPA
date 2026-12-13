import SwiftUI

/// A standalone iPhone/iPad app for testing text entry and persistence.
@main
struct Scratchpad: App {
    @AppStorage("draft") private var draft = ""

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    TextEditor(text: $draft)
                        .font(.body)
                        .accessibilityLabel("Note")
                    Divider()
                    Label("\(draft.count) characters", systemImage: "textformat")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding()
                .navigationTitle("Scratchpad")
            }
        }
    }
}
