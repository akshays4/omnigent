// BadgeLink.swift - Bluetooth LE link from the watch to the badge.
//
// One job: send a list of commands to the badge and report success.
//   sync([cmd1, cmd2]) -> connect if needed -> write each (with response) -> done
// It also reads the badge status and passes it to `onStatus`.
//
// All CoreBluetooth calls and callbacks run on the main queue
// (CBCentralManager(queue: nil)). Callers call it from the main thread.

import Combine
import CoreBluetooth
import Foundation

final class BadgeLink: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum LinkState: String {
        case bluetoothOff = "Bluetooth off"
        case unauthorized = "Bluetooth not allowed"
        case unsupported = "No Bluetooth LE"
        case idle = "Not connected"
        case searching = "Searching…"
        case connecting = "Connecting…"
        case ready = "Connected"
    }

    @Published private(set) var state: LinkState = .idle
    @Published private(set) var status: BadgeStatus?
    @Published private(set) var lastSyncOK: Bool?

    /// Called on the main thread each time the badge sends its status.
    var onStatus: ((BadgeStatus) -> Void)?

    private let serviceUUID = CBUUID(string: BadgeProtocol.serviceUUID)
    private let commandUUID = CBUUID(string: BadgeProtocol.commandUUID)
    private let statusUUID = CBUUID(string: BadgeProtocol.statusUUID)
    private let savedIDKey = "badge.peripheralID"

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var commandChar: CBCharacteristic?

    private var queue: [Data] = []
    private var inFlight = 0
    private var writeFailed = false
    private var completions: [(Bool) -> Void] = []
    private var timeoutWork: DispatchWorkItem?
    private var wantConnection = false
    private var disconnectWhenDone = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    private var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: savedIDKey).flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: savedIDKey) }
    }

    var hasPairedBadge: Bool { savedID != nil }

    // MARK: Public API (main thread)

    /// Sends the commands. `completion(true)` when the badge confirmed every write.
    func sync(_ commands: [Data], timeout: TimeInterval, completion: @escaping (Bool) -> Void) {
        queue += commands
        completions.append(completion)
        disconnectWhenDone = false
        if timeoutWork == nil {
            let work = DispatchWorkItem { [weak self] in self?.timedOut() }
            timeoutWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
        }
        connectIfNeeded()
        if state == .ready { flush() }
    }

    /// Disconnects now, or after the current sync ends.
    func disconnectWhenIdle() {
        if completions.isEmpty {
            disconnect()
        } else {
            disconnectWhenDone = true
        }
    }

    func disconnect() {
        wantConnection = false
        if central.isScanning { central.stopScan() }
        if let p = peripheral, p.state != .disconnected {
            central.cancelPeripheralConnection(p)
        }
    }

    /// Forgets the saved badge. The next sync scans for a new one.
    func forgetBadge() {
        disconnect()
        savedID = nil
        peripheral?.delegate = nil
        peripheral = nil
        commandChar = nil
        status = nil
        state = .idle
    }

    // MARK: Connection

    private func connectIfNeeded() {
        wantConnection = true
        guard central.state == .poweredOn else { return }  // resumes in didUpdateState
        if let p = peripheral {
            switch p.state {
            case .connected:
                if commandChar == nil { p.discoverServices([serviceUUID]) }
                return
            case .connecting:
                return
            default:
                break
            }
        }
        if let id = savedID, let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            peripheral = p
            p.delegate = self
            state = .connecting
            central.connect(p, options: nil)
            return
        }
        if !central.isScanning {
            state = .searching
            // Duplicates on: a weak first advert must not hide the badge for the whole scan.
            central.scanForPeripherals(withServices: [serviceUUID],
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
    }

    private func flush() {
        guard let p = peripheral, let c = commandChar, p.state == .connected else { return }
        while !queue.isEmpty {
            p.writeValue(queue.removeFirst(), for: c, type: .withResponse)
            inFlight += 1
        }
        if inFlight == 0 && !completions.isEmpty { finish(success: !writeFailed) }
    }

    private func finish(success: Bool) {
        timeoutWork?.cancel()
        timeoutWork = nil
        let done = completions
        completions = []
        queue = []
        inFlight = 0
        writeFailed = false
        lastSyncOK = success
        done.forEach { $0(success) }
        if disconnectWhenDone {
            disconnectWhenDone = false
            disconnect()
        }
    }

    private func timedOut() {
        timeoutWork = nil
        if central.isScanning { central.stopScan() }
        // Cancel a pending connect. Also drop a connection with writes still
        // in flight, so that their late answers cannot count for a new sync.
        if let p = peripheral, p.state == .connecting || (p.state == .connected && inFlight > 0) {
            central.cancelPeripheralConnection(p)
        }
        if state == .searching || state == .connecting { state = .idle }
        finish(success: false)
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            state = .idle
            if wantConnection { connectIfNeeded() }
        case .poweredOff:
            state = .bluetoothOff
        case .unauthorized:
            state = .unauthorized
        case .unsupported:
            state = .unsupported
        default:
            state = .idle
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // Pair only with a badge that is close (worn by the same person).
        let rssi = RSSI.intValue
        guard state == .searching, rssi != 127, rssi > -75 else { return }
        central.stopScan()
        savedID = peripheral.identifier
        self.peripheral = peripheral
        peripheral.delegate = self
        state = .connecting
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }  // ignore an old badge
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        guard peripheral == self.peripheral else { return }  // ignore an old badge
        state = .idle
        commandChar = nil
        if !completions.isEmpty { finish(success: false) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard peripheral == self.peripheral else { return }  // ignore an old badge
        state = .idle
        commandChar = nil
        if !completions.isEmpty { finish(success: false) }
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == self.peripheral else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            // No error and no badge service: this is not our badge. Forget it.
            if error == nil { savedID = nil }
            central.cancelPeripheralConnection(peripheral)  // fails this sync
            return
        }
        peripheral.discoverCharacteristics([commandUUID, statusUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard peripheral == self.peripheral else { return }
        for c in service.characteristics ?? [] {
            if c.uuid == commandUUID { commandChar = c }
            if c.uuid == statusUUID {
                peripheral.setNotifyValue(true, for: c)
                peripheral.readValue(for: c)
            }
        }
        guard commandChar != nil else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        state = .ready
        flush()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral == self.peripheral else { return }
        if error != nil { writeFailed = true }
        inFlight = max(0, inFlight - 1)
        if inFlight == 0 && queue.isEmpty && !completions.isEmpty {
            finish(success: !writeFailed)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral == self.peripheral, error == nil, characteristic.uuid == statusUUID,
              let value = characteristic.value, let s = BadgeStatus(data: value) else { return }
        status = s
        onStatus?(s)
    }
}
