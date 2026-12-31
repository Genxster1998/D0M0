//
//  ADBCables.swift
//  Domo
//
//  Phones on this Mac's USB ports that have debugging on. macOS tells about
//  them, so adb needn't run just to find out.
//

import Foundation
import IOKit

final class ADBCables {
    /// adb goes by the same serial numbers.
    private(set) var serials: Set<String> = []
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var onChange: () -> Void = {}

    /// The part of a USB device that adb speaks to has these three numbers.
    private static var matching: CFDictionary {
        ["IOProviderClass": "IOUSBHostInterface",
         "IOPropertyMatch": ["bInterfaceClass": 255, "bInterfaceSubClass": 66, "bInterfaceProtocol": 1]] as CFDictionary
    }

    func start(onChange: @escaping () -> Void) {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        self.onChange = onChange
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for (event, callback) in [
            (kIOFirstMatchNotification, { me, iterator in ADBCables.changed(me, iterator) } as IOServiceMatchingCallback),
            (kIOTerminatedNotification, { me, iterator in ADBCables.changed(me, iterator) } as IOServiceMatchingCallback),
        ] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, event, Self.matching, callback, me, &iterator) == KERN_SUCCESS else { continue }
            iterators.append(iterator)
            Self.empty(iterator)
        }
        look()
    }

    func stop() {
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
        serials = []
        onChange = {}
    }

    private nonisolated static func changed(_ me: UnsafeMutableRawPointer?, _ iterator: io_iterator_t) {
        // It says nothing more until all of it was taken.
        empty(iterator)
        guard let me else { return }
        let cables = Unmanaged<ADBCables>.fromOpaque(me)
        MainActor.assumeIsolated { cables.takeUnretainedValue().look() }
    }

    private nonisolated static func empty(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private func look() {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, Self.matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        var found = Set<String>()
        while case let service = IOIteratorNext(iterator), service != 0 {
            let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            let serial = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "USB Serial Number" as CFString, kCFAllocatorDefault, options) as? String
            found.insert(serial ?? "unknown")
            IOObjectRelease(service)
        }
        guard found != serials else { return }
        serials = found
        onChange()
    }

    #if DEBUG
    /// Pretend cables, for tests.
    func plugIn(_ serial: String) {
        serials.insert(serial)
        onChange()
    }
    #endif
}
