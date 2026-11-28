import Foundation
#if os(iOS)
import UIKit
#else
import IOKit.pwr_mgt
#endif

@MainActor
final class AwakeKeeper {
    #if os(macOS)
    private var assertion: IOPMAssertionID = 0
    #endif

    func setEnabled(_ enabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = enabled
        #else
        if enabled, assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                      IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                      "Reading live translations" as CFString, &assertion)
        } else if !enabled, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
        #endif
    }
}
