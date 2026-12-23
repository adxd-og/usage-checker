import CoreGraphics
import Foundation
import IOKit.ps

/// Whether this Mac has a lid to close or a battery to run down (spec 2026-12-23 UX pass § U3,
/// O22): what decides that the keep-awake card and its Settings section are offered.
struct KeepAwakeHardware: Equatable, Sendable {
    var hasBuiltInDisplay: Bool
    var hasBattery: Bool

    static let portable = KeepAwakeHardware(hasBuiltInDisplay: true, hasBattery: true)

    /// Read once, when the model is made. A MacBook whose lid is closed then has no built-in
    /// display online; its battery says what it is.
    static var live: KeepAwakeHardware {
        KeepAwakeHardware(hasBuiltInDisplay: liveBuiltInDisplay(), hasBattery: liveBattery())
    }

    /// A mode that is on, or may be, shows the card anywhere: its Cancel is there. So does a
    /// failure: the card's line may be all that says the Mac cannot sleep.
    static func isShown(
        _ hardware: KeepAwakeHardware, isArmed: Bool, isOwed: Bool, hasFailure: Bool = false
    ) -> Bool {
        hardware.hasBuiltInDisplay || hardware.hasBattery || isArmed || isOwed || hasFailure
    }

    private static func liveBuiltInDisplay() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) != 0 }
    }

    /// The internal battery as the helper reads it (`KeepAwakeReadings.power`): a UPS is not one.
    private static func liveBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        let descriptions = sources.compactMap { source in
            IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
        }
        return KeepAwakeReadings.power(fromDescriptions: descriptions) != nil
    }
}
