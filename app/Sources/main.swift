import Foundation
import SwiftUI

if let request = PendingColdBoot.consumeValid() ?? GuestLaunchRequest.parse(from: CommandLine.arguments) {
    if let err = GuestBinaryLoader.bootBeforeUIApplicationMain(request: request) {
        MainActor.assumeIsolated {
            LaunchCoordinator.shared.bootError = err
        }
        ArivaStoreApp.main()
    }
} else {
    ArivaStoreApp.main()
}
