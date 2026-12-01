import SwiftUI

struct ContentView: View {
    @StateObject private var model = ReelModel()
    @State private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                PreviewView(model: model)
                ScrubberView(model: model)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .padding(6)
                }
            }

            Divider()

            SidebarView(model: model)
                .frame(width: 300)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
            return !urls.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .onAppear(perform: openPendingFiles)
        .onReceive(NotificationCenter.default.publisher(for: .reelOpenFiles)) { _ in openPendingFiles() }
        .alert("Something went wrong",
               isPresented: Binding(get: { model.errorMessage != nil },
                                    set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private func openPendingFiles() {
        let urls = AppDelegate.pendingURLs
        AppDelegate.pendingURLs.removeAll()
        if !urls.isEmpty { model.open(urls) }
    }
}
