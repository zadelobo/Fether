import SwiftUI

@main
struct PhoneDriveApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Any departure from .active (call, notification shade, app switch,
            // Control Center) zeroes inputs and closes the connection.
            if phase == .active {
                model.activate()
            } else {
                model.deactivate()
            }
        }
    }
}
