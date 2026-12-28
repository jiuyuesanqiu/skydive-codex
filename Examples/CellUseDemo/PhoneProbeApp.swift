import PhoneProbeCore
import SwiftUI
import UIKit

@main
struct PhoneProbeApp: App {
    init() {
        // An optional local build preference, overridden by the user's saved choice.
        if Bundle.main.object(forInfoDictionaryKey:"SkyDefaultRoute") as? String == "embedded" {
            UserDefaults.standard.register(defaults:["skydive.useEmbeddedVPN":true])
        }
        SessionActivity.clearPreviousSessions()
        ContinuedWork.shared.prepareConfiguration()
    }
    var body: some Scene {
        WindowGroup { GlideHome() }
    }
}
