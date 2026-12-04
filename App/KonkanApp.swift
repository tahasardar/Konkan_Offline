import SwiftUI

@main
struct KonkanApp: App {
    var body: some Scene {
        WindowGroup {
            AppRootView()
                .preferredColorScheme(.dark)
                #if os(macOS)
                .frame(minWidth: 820, minHeight: 640)
                // The card room opens full screen (the green button or ⌃⌘F leaves it).
                .onAppear {
                    DispatchQueue.main.async {
                        if let window = NSApp.windows.first(where: { $0.isVisible }), !window.styleMask.contains(.fullScreen) {
                            window.toggleFullScreen(nil)
                        }
                    }
                }
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 850)
        .windowStyle(.hiddenTitleBar)
        #endif
    }
}
