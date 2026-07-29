import SwiftUI

@main
struct VolumeMixerApp: App {
    @StateObject private var store = MixerStore()

    var body: some Scene {
        MenuBarExtra("Volume Mixer", systemImage: "slider.horizontal.3") {
            MixerView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
