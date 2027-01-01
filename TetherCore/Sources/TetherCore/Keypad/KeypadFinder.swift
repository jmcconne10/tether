import Foundation
import IOKit
import IOKit.serial

/// Finds serial ports whose USB device has the keypad's IDs. It only reads the system's device list: nothing is opened, so
/// other serial devices aren't disturbed. Checked by hand, because it needs a real device.
public enum KeypadFinder {
    /// Espressif's "USB JTAG/serial debug unit". Other Espressif boards share it, hence the `hello` check.
    private static let vendorID = 0x303A, productID = 0x1001

    public static func devices() -> [KeypadDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &iterator)
            == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [KeypadDevice] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            // The USB IDs belong to a parent of the serial port.
            func property(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            }
            var id: UInt64 = 0
            guard property("idVendor") as? Int == vendorID, property("idProduct") as? Int == productID,
                  let path = property(kIOCalloutDeviceKey) as? String,
                  IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { continue }
            found.append(KeypadDevice(path: path, id: id))
        }
        return found
    }
}
