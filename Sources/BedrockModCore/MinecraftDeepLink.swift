#if canImport(UIKit)
import Foundation
import UIKit

/// Hands the documented Minecraft servers-tab URI to iOS.
/// This does not confirm that Minecraft opened successfully and does not load MODs.
@MainActor
public enum MinecraftDeepLink {
    public static let serversTabURL = URL(string: "minecraft://openServersTab")!

    public static func openServersTab(completion: @escaping (Bool) -> Void) {
        UIApplication.shared.open(serversTabURL, options: [:], completionHandler: completion)
    }
}
#endif
