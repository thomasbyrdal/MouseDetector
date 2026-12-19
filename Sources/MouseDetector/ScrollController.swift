import AppKit
import Foundation

/// Reads and writes the system Natural Scrolling setting.
/// Writing `com.apple.swipescrolldirection` alone does not take effect until logout,
/// so this uses the same private switch System Settings uses when it is available.
@MainActor
enum ScrollController {
    private typealias Getter = @convention(c) () -> Bool
    private typealias Setter = @convention(c) (Bool) -> Void

    private static let framework = dlopen(
        "/System/Library/PrivateFrameworks/PreferencePanesSupport.framework/PreferencePanesSupport",
        RTLD_LAZY
    )
    private static let getter: Getter? = framework
        .flatMap { dlsym($0, "swipeScrollDirection") }
        .map { unsafeBitCast($0, to: Getter.self) }
    private static let setter: Setter? = framework
        .flatMap { dlsym($0, "setSwipeScrollDirection") }
        .map { unsafeBitCast($0, to: Setter.self) }
    private static let preferenceKey = "com.apple.swipescrolldirection" as CFString

    static var liveSwitchAvailable: Bool { setter != nil }

    static var naturalScrollingEnabled: Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        if let getter { return getter() }
        return (CFPreferencesCopyAppValue(preferenceKey, kCFPreferencesAnyApplication) as? Bool) ?? true
    }

    @discardableResult
    static func setNaturalScrolling(_ enabled: Bool) -> Bool {
        if naturalScrollingEnabled == enabled {
            return true
        }

        if let setter {
            setter(enabled)
        } else {
            CFPreferencesSetAppValue(preferenceKey, enabled as CFBoolean, kCFPreferencesAnyApplication)
            CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        }

        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("SwipeScrollDirectionDidChangeNotification"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )

        return naturalScrollingEnabled == enabled
    }
}
