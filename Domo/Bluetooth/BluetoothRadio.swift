//
//  BluetoothRadio.swift
//  Domo
//
//  This Mac's Bluetooth: finds phones by the numbers that they send out, and
//  opens channels to them. All of it happens on a queue of its own.
//

import CoreBluetooth
import Foundation

nonisolated final class BluetoothRadio: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    struct Found: @unchecked Sendable {
        let beacon: UUID
        /// Where the phone takes channels.
        let psm: CBL2CAPPSM
        fileprivate let peripheral: CBPeripheral
    }

    private let queue = DispatchQueue(label: "com.genx.domo.bluetooth", qos: .userInitiated)
    private var manager: CBCentralManager?
    private var wanted: [CBUUID] = []
    private var onFind: (@Sendable (Found) -> Void)?
    private var connecting: [UUID: [(Result<Void, Error>) -> Void]] = [:]
    /// CoreBluetooth answers them in the order that they were asked for.
    private var opening: [UUID: [(Result<CBL2CAPChannel, Error>) -> Void]] = [:]
    /// Phones in use. CoreBluetooth forgets those that nobody holds.
    private var held: [UUID: CBPeripheral] = [:]

    /// Until `rest`. Tells of each phone once.
    func look(for beacons: [UUID], onFind: @escaping @Sendable (Found) -> Void) {
        queue.async { [self] in
            wanted = beacons.map(CBUUID.init(nsuuid:))
            self.onFind = onFind
            if manager == nil { manager = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
            scan()
        }
    }

    func rest() {
        queue.async { [self] in
            wanted = []
            onFind = nil
            if manager?.state == .poweredOn, manager?.isScanning == true { manager?.stopScan() }
        }
    }

    private func scan() {
        guard let manager, manager.state == .poweredOn, !wanted.isEmpty else { return }
        manager.stopScan()
        // The channel's number comes in a second message, and may be missing in the first.
        manager.scanForPeripherals(withServices: wanted, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    /// Opens the channel, and connects first. macOS has only one to each phone
    /// at a time. Not for the main thread, as it waits.
    func channel(to found: Found) throws -> ByteSocket {
        try waiting(8) { done in self.connect(found.peripheral, done) }
        let channel: CBL2CAPChannel = try waiting(8) { done in
            let id = found.peripheral.identifier
            guard found.peripheral.state == .connected else { return done(.failure(SocketFailure.closed)) }
            self.opening[id, default: []].append(done)
            found.peripheral.openL2CAPChannel(found.psm)
        }
        return try BluetoothChannel.socket(over: channel)
    }

    func leave(_ found: Found) {
        queue.async { [self] in
            held[found.peripheral.identifier] = nil
            if manager?.state == .poweredOn { manager?.cancelPeripheralConnection(found.peripheral) }
        }
    }

    private func connect(_ peripheral: CBPeripheral, _ done: @escaping (Result<Void, Error>) -> Void) {
        guard let manager, manager.state == .poweredOn else { return done(.failure(SocketFailure.closed)) }
        if peripheral.state == .connected { return done(.success(())) }
        peripheral.delegate = self
        held[peripheral.identifier] = peripheral
        connecting[peripheral.identifier, default: []].append(done)
        manager.connect(peripheral)
    }

    private func waiting<Value>(_ seconds: Double, _ start: @escaping (@escaping (Result<Value, Error>) -> Void) -> Void) throws -> Value {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<Value, Error>?
        queue.async { start { if result == nil { result = $0; done.signal() } } }
        guard done.wait(timeout: .now() + seconds) == .success else {
            // Whatever comes later finds nobody.
            queue.sync { if result == nil { result = .failure(SocketFailure.timedOut) } }
            return try result!.get()
        }
        return try queue.sync { result! }.get()
    }

    private func drop(_ id: UUID, _ error: Error) {
        connecting.removeValue(forKey: id)?.forEach { $0(.failure(error)) }
        opening.removeValue(forKey: id)?.forEach { $0(.failure(error)) }
        held[id] = nil
    }

    // MARK: - CoreBluetooth

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: scan()
        case .unauthorized: DomoLog("[Bluetooth] macOS doesn't let Domo use Bluetooth")
        default: for id in Set(connecting.keys).union(opening.keys) { drop(id, SocketFailure.closed) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        let sent = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        guard let onFind, let (beacon, data) = sent.first(where: { wanted.contains($0.key) }), let psm = data.first, psm > 0,
              let uuid = UUID(uuidString: beacon.uuidString) else { return }
        wanted.removeAll { $0 == beacon }
        onFind(Found(beacon: uuid, psm: CBL2CAPPSM(psm), peripheral: peripheral))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connecting.removeValue(forKey: peripheral.identifier)?.forEach { $0(.success(())) }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        drop(peripheral.identifier, error ?? SocketFailure.closed)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        drop(peripheral.identifier, error ?? SocketFailure.closed)
    }

    func peripheral(_ peripheral: CBPeripheral, didOpen channel: CBL2CAPChannel?, error: Error?) {
        guard var waiting = opening[peripheral.identifier], !waiting.isEmpty else { return }
        let done = waiting.removeFirst()
        opening[peripheral.identifier] = waiting.isEmpty ? nil : waiting
        done(channel.map { .success($0) } ?? .failure(error ?? SocketFailure.closed))
    }
}

nonisolated extension BluetoothChannel {
    /// The threads keep the rest of it for as long as it's open.
    static func socket(over channel: CBL2CAPChannel) throws -> ByteSocket { try BluetoothChannel(channel).socket }
}
