import SwiftUI

@main
struct OpenIPA: App {
    @ViewState private var library = Library()

    var body: some Scene {
        Window("OpenIPA", id: "library") {
            LibraryView(library: library)
                .frame(minWidth: 810, minHeight: 590)
                .onAppear(perform: library.reload)
                .onDisappear { library.controls.stop() }
        }
        .defaultSize(width: 960, height: 690)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import IPA…", action: library.choose)
                    .keyboardShortcut("o")
                    .disabled(library.busy)
            }
        }
    }
}

// Select the property wrapper on SDKs that also expose a State macro.
// This keeps builds working with Command Line Tools alone.
typealias ViewState<Value> = SwiftUI.State<Value>
