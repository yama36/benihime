import Foundation
import IOKit
import IOKit.hid
import Testing
@testable import benihime

struct BuiltInKeyboardTests {
    @Test func keyboardAndTrackpadMayHaveTheSameNameButDifferentUsages() {
        let keyboard = [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6]
        let pointer = [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2]
        let vendor = [kIOHIDDeviceUsagePageKey: 0xff00, kIOHIDDeviceUsageKey: 6]
        #expect(BuiltInKeyboard.declaresKeyboard([keyboard] as NSArray))
        #expect(BuiltInKeyboard.declaresKeyboard([pointer, keyboard] as NSArray))
        #expect(!BuiltInKeyboard.declaresKeyboard([pointer, vendor] as NSArray))
        #expect(!BuiltInKeyboard.declaresKeyboard(nil))
    }

    private func matches(_ device: Bool?, _ driver: Bool?, virtual: Bool = false,
                         transport: String? = "SPI", vendor: Int? = 0x05ac,
                         product: String? = "Apple Internal Keyboard / Trackpad") -> Bool {
        BuiltInKeyboard.isInternal(virtual: virtual, device: device, driver: driver,
                                    transport: transport, vendor: vendor, product: product)
    }

    @Test func acceptsTheInternalKeyboardFlagFromItsDriverOnlyWhenNeeded() {
        #expect(matches(nil, true, transport: nil, vendor: nil, product: nil))
        #expect(matches(true, false, transport: "USB"))
        #expect(!matches(false, true))
        #expect(!matches(nil, false))
        #expect(!matches(true, true, virtual: true))
        #expect(!matches(true, true, transport: "Virtual"))
        #expect(!matches(nil, true, transport: "Bluetooth Low Energy"))
    }

    @Test func unnamedOrExternalDevicesNeverMatchJustByProductOrVendor() {
        #expect(matches(nil, nil))
        #expect(matches(nil, nil, product: "Apple Internal Keyboard"))
        #expect(!matches(nil, nil, transport: "USB"))
        #expect(!matches(nil, nil, vendor: 0x1234))
        #expect(!matches(nil, nil, product: "Magic Keyboard"))
        #expect(!matches(nil, nil, product: nil))
        #expect(!matches(nil, nil, transport: nil, vendor: nil, product: nil))
    }

    @Test func onlyCapsLockInputAndOutputElementsAreSelected() {
        let key = BuiltInKeyboard.Element.key
        let lamp = BuiltInKeyboard.Element.lamp
        let input = key.matching as NSDictionary
        let output = lamp.matching as NSDictionary
        #expect(input[kIOHIDElementUsagePageKey] as? Int == 7)
        #expect(input[kIOHIDElementUsageKey] as? Int == 0x39)
        #expect(output[kIOHIDElementUsagePageKey] as? Int == 8)
        #expect(output[kIOHIDElementUsageKey] as? Int == 2)
        #expect(key.accepts(kIOHIDElementTypeInput_Button))
        #expect(key.accepts(kIOHIDElementTypeInput_Misc))
        #expect(key.accepts(kIOHIDElementTypeInput_ScanCodes))
        #expect(!key.accepts(kIOHIDElementTypeOutput))
        #expect(!lamp.accepts(kIOHIDElementTypeInput_Button))
        #expect(lamp.accepts(kIOHIDElementTypeOutput))
    }

    @Test func distinguishesAccessConflictsFromMissingDevicesAndPermissions() {
        #expect(KeyboardIssue.opening(kIOReturnExclusiveAccess) == .occupied)
        #expect(KeyboardIssue.opening(kIOReturnBusy) == .occupied)
        #expect(KeyboardIssue.opening(kIOReturnNotPermitted) == .denied)
        #expect(KeyboardIssue.opening(kIOReturnNotPrivileged) == .denied)
        #expect(KeyboardIssue.opening(kIOReturnError) == .connection)
        #expect(Set(KeyboardIssue.allCases.map(\.description)).count == KeyboardIssue.allCases.count)
        #expect(CapsLockInputState.permissionRequired.issue == nil)
        #expect(CapsLockInputState.unavailable(.missing).issue == .missing)
    }
}
