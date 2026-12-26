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

    @Test func identifiesOnlyTheKarabinerKeyboardDriverOrItsPublishedIdentity() {
        func matches(_ product: String?, manufacturer: String? = "pqrs.org", vendor: Int? = 0x16c0,
                     driver: Bool = false) -> Bool {
            BuiltInKeyboard.isKarabiner(driver: driver, manufacturer: manufacturer, vendor: vendor, product: product)
        }
        let name = "Karabiner DriverKit VirtualHIDKeyboard 1.7.0"
        #expect(matches(name))
        #expect(matches(name, vendor: 0x05ac))
        #expect(matches(name, manufacturer: nil))
        #expect(matches(nil, manufacturer: nil, vendor: nil, driver: true))
        #expect(!matches(name, manufacturer: "Other"))
        #expect(!matches(name, manufacturer: nil, vendor: 42))
        #expect(!matches("Karabiner DriverKit VirtualHIDPointing 1.7.0"))
        #expect(!matches("Karabiner DriverKit VirtualHIDKeyboardExtra"))
        #expect(!matches("Other Karabiner Keyboard"))
        #expect(!matches(nil))
    }

    @Test(arguments: KeyboardIssue.allCases)
    func fallsBackOnlyWhenThePhysicalKeyboardIsBusyOrHidden(issue: KeyboardIssue) throws {
        var opened: [BuiltInKeyboard.Source] = []
        let result = BuiltInKeyboard.selectKey { source -> Result<Int, KeyboardIssue> in
            opened.append(source)
            return source == .builtIn ? .failure(issue) : .success(2)
        }
        if issue == .occupied || issue == .missing {
            let (device, source) = try result.get()
            #expect(device == 2 && source == .karabiner)
            #expect(opened == [.builtIn, .karabiner])
        } else {
            #expect(opened == [.builtIn])
            #expect(throws: issue) { try result.get() }
        }
    }

    @Test func neverOpensBothInputsAndPreservesTheReasonForFailure() throws {
        var opened: [BuiltInKeyboard.Source] = []
        let (device, source) = try BuiltInKeyboard.selectKey { source in
            opened.append(source)
            return .success(1)
        }.get()
        #expect(opened == [.builtIn] && source == .builtIn && device == 1)
        func unavailable(_ why: KeyboardIssue) throws {
            _ = try BuiltInKeyboard.selectKey { source -> Result<Int, KeyboardIssue> in
                .failure(source == .builtIn ? .occupied : why)
            }.get()
        }
        #expect(throws: KeyboardIssue.occupied) { try unavailable(.missing) }
        #expect(throws: KeyboardIssue.discovery) { try unavailable(.discovery) }
        #expect(throws: KeyboardIssue.karabinerUnavailable) { try unavailable(.occupied) }
        #expect(throws: KeyboardIssue.karabinerUnavailable) { try unavailable(.element) }
        #expect(throws: KeyboardIssue.denied) { try unavailable(.denied) }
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
