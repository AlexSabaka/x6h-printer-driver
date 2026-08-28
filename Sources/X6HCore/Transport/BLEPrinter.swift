import Foundation
@preconcurrency import CoreBluetooth

public struct DiscoveredPrinter: CustomStringConvertible {
    public let name: String
    public let id: UUID
    public let rssi: Int
    public let hasPrintService: Bool
    public var description: String {
        "\(name.padding(toLength: 20, withPad: " ", startingAt: 0)) rssi=\(rssi)  \(id)\(hasPrintService ? "  [AE30]" : "")"
    }
}

public enum BLEError: Error, CustomStringConvertible {
    case poweredOff, unauthorized, unsupported
    case notFound(String)
    case timeout(String)
    case disconnected
    case missingCharacteristic
    case failed(String)

    public var description: String {
        switch self {
        case .poweredOff: return "Bluetooth is powered off"
        case .unauthorized: return "Bluetooth access not authorized for this process (System Settings → Privacy → Bluetooth)"
        case .unsupported: return "Bluetooth LE unsupported"
        case .notFound(let s): return "printer not found: \(s)"
        case .timeout(let s): return "timeout: \(s)"
        case .disconnected: return "printer disconnected"
        case .missingCharacteristic: return "AE01/AE02 characteristics not found on AE30 service"
        case .failed(let s): return s
        }
    }
}

/// One-shot continuation that ignores late/duplicate resumes (lets timeouts race delegates safely).
final class Waiter<T>: @unchecked Sendable {
    private var cont: CheckedContinuation<T, Error>?
    init(_ c: CheckedContinuation<T, Error>) { cont = c }
    var isPending: Bool { cont != nil }
    func resume(_ r: Result<T, Error>) {
        guard let c = cont else { return }
        cont = nil
        c.resume(with: r)
    }
}

/// CoreBluetooth transport for the X6h. All CB state lives on `queue`.
public final class BLEPrinter: NSObject, @unchecked Sendable {
    public static let serviceUUID = CBUUID(string: "AE30")
    public static let writeUUID = CBUUID(string: "AE01")
    public static let notifyUUID = CBUUID(string: "AE02")
    public static let namePrefixes = ["X6h-", "X6H-", "x6h-"]

    public var log: (String) -> Void = { _ in }
    public var onDisconnect: (() -> Void)?
    public var isConnected: Bool { queue.sync { peripheral?.state == .connected && writeChar != nil } }
    public var connectedName: String? { queue.sync { peripheral?.state == .connected ? peripheral?.name : nil } }
    public var chunkSize = 180          // TinyPrint imgMTU for the X6h profile
    public var chunkDelayMs = 4         // TinyPrint "interval"

    private let queue = DispatchQueue(label: "x6h.ble")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var parser = PacketParser()

    private var found: [UUID: (p: CBPeripheral, name: String, rssi: Int, svc: Bool)] = [:]
    private var stateWaiters: [Waiter<Void>] = []
    private var connectWaiter: Waiter<Void>?
    private var readyWaiters: [Waiter<Void>] = []
    private var pauseWaiters: [Waiter<Void>] = []
    private var replyWaiters: [(cmd: UInt8, w: Waiter<Packet>)] = []
    private(set) var paused = false
    private var replySeq = 0
    private var replyLog: [(seq: Int, pkt: Packet)] = []
    public var lastReplies: [Packet] { queue.sync { replyLog.map { $0.pkt } } }
    /// Monotonic count of replies received so far; use with `waitForReply(after:)`.
    public var replyCount: Int { queue.sync { replySeq } }

    public override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: queue,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    // MARK: - Public async API

    public func waitPoweredOn(timeout: TimeInterval = 5) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                let w = Waiter(c)
                if let r = self.stateResult() { w.resume(r); return }
                self.stateWaiters.append(w)
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    let msg = self.central.state == .unknown
                        ? "waiting for Bluetooth permission (System Settings → Privacy & Security → Bluetooth)"
                        : "Bluetooth did not power on"
                    w.resume(.failure(BLEError.timeout(msg)))
                }
            }
        }
    }

    /// True once the system has answered the permission prompt and the radio is on.
    public var isPoweredOn: Bool { queue.sync { central.state == .poweredOn } }

    /// Scan for `duration` seconds. `all == false` keeps only X6h-looking devices.
    public func scan(duration: TimeInterval, all: Bool = false) async throws -> [DiscoveredPrinter] {
        try await waitPoweredOn()
        queue.sync {
            found.removeAll()
            central.scanForPeripherals(withServices: nil,
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
        try await Task.sleep(nanoseconds: UInt64(duration * 1e9))
        return queue.sync {
            central.stopScan()
            return snapshot(all: all)
        }
    }

    /// Connect to the first printer matching `target` (name prefix / full name / UUID), or any X6h.
    public func connect(target: String? = nil, timeout: TimeInterval = 10, powerOnTimeout: TimeInterval = 5) async throws {
        try await waitPoweredOn(timeout: powerOnTimeout)
        queue.sync {
            found.removeAll()
            central.scanForPeripherals(withServices: nil, options: nil)
        }
        let deadline = Date().addingTimeInterval(timeout)
        var match: CBPeripheral?
        while match == nil {
            if Date() > deadline {
                queue.sync { central.stopScan() }
                throw BLEError.notFound(target ?? "no device named \(BLEPrinter.namePrefixes.joined(separator: "/"))* advertising — is the printer on?")
            }
            try await Task.sleep(nanoseconds: 150_000_000)
            match = queue.sync {
                for (id, e) in found where BLEPrinter.matches(e.name, id: id, svc: e.svc, target: target) {
                    return e.p
                }
                return nil
            }
        }
        let p = match!
        log("connecting to \(p.name ?? "?") \(p.identifier)")
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                self.central.stopScan()
                let w = Waiter(c)
                self.connectWaiter = w
                self.peripheral = p
                p.delegate = self
                self.central.connect(p, options: nil)
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    w.resume(.failure(BLEError.timeout("connect/discover took > \(Int(timeout)) s")))
                }
            }
        }
        log("ready: write=\(writeChar != nil) notify=\(notifyChar != nil) mtu=\(queue.sync { p.maximumWriteValueLength(for: .withoutResponse) })")
    }

    public func disconnect() {
        queue.sync {
            if let p = peripheral { central.cancelPeripheralConnection(p) }
            peripheral = nil
        }
    }

    /// Stream packets as one byte stream in ≤ chunkSize writes, honoring 0xAE pause/resume.
    public func send(_ packets: [[UInt8]], progress: ((Int, Int) -> Void)? = nil) async throws {
        let stream = packets.flatMap { $0 }
        try await sendBytes(stream, progress: progress)
    }

    public func sendBytes(_ stream: [UInt8], progress: ((Int, Int) -> Void)? = nil) async throws {
        let (p, ch) = try queue.sync { () throws -> (CBPeripheral, CBCharacteristic) in
            guard let p = peripheral, let ch = writeChar, p.state == .connected else { throw BLEError.disconnected }
            return (p, ch)
        }
        let mtu = min(chunkSize, max(20, p.maximumWriteValueLength(for: .withoutResponse)))
        var offset = 0
        while offset < stream.count {
            guard queue.sync(execute: { self.writeChar != nil && p.state == .connected }) else { throw BLEError.disconnected }
            try await waitIfPaused()
            try await waitReady(p)
            let end = min(offset + mtu, stream.count)
            let chunk = Data(stream[offset ..< end])
            queue.sync { p.writeValue(chunk, for: ch, type: .withoutResponse) }
            offset = end
            progress?(offset, stream.count)
            if chunkDelayMs > 0 { try await Task.sleep(nanoseconds: UInt64(chunkDelayMs) * 1_000_000) }
        }
    }

    /// Write one packet and wait for the first reply carrying `expect` (default: same cmd id).
    public func query(_ packet: [UInt8], expect: UInt8? = nil, timeout: TimeInterval = 3) async throws -> Packet {
        let cmd = expect ?? packet[2]
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<Packet, Error>) in
            queue.async {
                let w = Waiter(c)
                self.replyWaiters.append((cmd, w))
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    w.resume(.failure(BLEError.timeout(String(format: "no reply to 0x%02X", cmd))))
                }
            }
            Task {
                do { try await self.sendBytes(packet) } catch {
                    self.queue.async { self.replyWaiters.first { $0.cmd == cmd }?.w.resume(.failure(error)) }
                }
            }
        }
    }

    /// Wait for a reply with `cmd` that arrived after reply number `seq` (or arrives within `timeout`).
    /// The printer answers a queued 0xA3 only once it has processed everything before it, which makes
    /// the job's trailing 0xA3 a completion signal.
    public func waitForReply(cmd: UInt8, after seq: Int, timeout: TimeInterval) async throws -> Packet {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Packet, Error>) in
            queue.async {
                let w = Waiter(c)
                if let hit = self.replyLog.first(where: { $0.seq > seq && $0.pkt.cmd == cmd }) {
                    w.resume(.success(hit.pkt)); return
                }
                self.replyWaiters.append((cmd, w))
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    w.resume(.failure(BLEError.timeout(String(format: "no 0x%02X reply within %.0f s", cmd, timeout))))
                }
            }
        }
    }

    /// Wait until the printer stops reporting busy (polls 0xA3).
    public func waitIdle(timeout: TimeInterval = 60, poll: TimeInterval = 0.5) async throws -> DeviceState {
        let deadline = Date().addingTimeInterval(timeout)
        var last = DeviceState(raw: [])
        var idleStreak = 0
        while Date() < deadline {
            last = DeviceState(raw: try await query(Commands.devState()).payload)
            idleStreak = last.busy ? 0 : idleStreak + 1
            if idleStreak >= 2 { return last }
            try await Task.sleep(nanoseconds: UInt64(poll * 1e9))
        }
        return last
    }

    // MARK: - Internals

    static func matches(_ name: String, id: UUID, svc: Bool, target: String?) -> Bool {
        if let t = target, !t.isEmpty {
            if id.uuidString.caseInsensitiveCompare(t) == .orderedSame { return true }
            return name.lowercased().hasPrefix(t.lowercased())
        }
        return svc || namePrefixes.contains { name.hasPrefix($0) }
    }

    private func snapshot(all: Bool) -> [DiscoveredPrinter] {
        found.compactMap { id, e in
            guard all || BLEPrinter.matches(e.name, id: id, svc: e.svc, target: nil) else { return nil }
            return DiscoveredPrinter(name: e.name, id: id, rssi: e.rssi, hasPrintService: e.svc)
        }.sorted { $0.rssi > $1.rssi }
    }

    private func stateResult() -> Result<Void, Error>? {
        switch central.state {
        case .poweredOn: return .success(())
        case .poweredOff: return .failure(BLEError.poweredOff)
        case .unauthorized: return .failure(BLEError.unauthorized)
        case .unsupported: return .failure(BLEError.unsupported)
        default: return nil
        }
    }

    private func waitIfPaused() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                let w = Waiter(c)
                guard self.paused else { w.resume(.success(())); return }
                self.log("flow: paused by printer, waiting…")
                self.pauseWaiters.append(w)
                self.queue.asyncAfter(deadline: .now() + 60) {
                    w.resume(.failure(BLEError.timeout("printer never resumed after pause")))
                }
            }
        }
    }

    private func waitReady(_ p: CBPeripheral) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                let w = Waiter(c)
                if p.canSendWriteWithoutResponse { w.resume(.success(())); return }
                self.readyWaiters.append(w)
                self.queue.asyncAfter(deadline: .now() + 10) {
                    w.resume(.failure(BLEError.timeout("peripheral never became ready for write")))
                }
            }
        }
    }

    private func handle(_ pkt: Packet) {
        if pkt.cmd == Cmd.flow.rawValue {
            let nowPaused = (pkt.payload.first ?? 0) == 0x10
            if nowPaused != paused { log("flow: \(nowPaused ? "PAUSE" : "RESUME")") }
            paused = nowPaused
            if !paused {
                let ws = pauseWaiters; pauseWaiters.removeAll()
                ws.forEach { $0.resume(.success(())) }
            }
            return
        }
        replySeq += 1
        replyLog.append((replySeq, pkt))
        if replyLog.count > 64 { replyLog.removeFirst() }
        if let i = replyWaiters.firstIndex(where: { $0.cmd == pkt.cmd }) {
            let w = replyWaiters.remove(at: i).w
            w.resume(.success(pkt))
        } else {
            log("rx: \(pkt)")
        }
    }
}

extension BLEPrinter: CBCentralManagerDelegate, CBPeripheralDelegate {
    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if let r = stateResult() {
            let ws = stateWaiters; stateWaiters.removeAll()
            ws.forEach { $0.resume(r) }
        }
    }

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                               advertisementData: [String: Any], rssi: NSNumber) {
        let adv = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = p.name ?? adv ?? found[p.identifier]?.name ?? ""
        let svcs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let svc = svcs.contains(BLEPrinter.serviceUUID) || (found[p.identifier]?.svc ?? false)
        found[p.identifier] = (p, name, rssi.intValue, svc)
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        log("connected, discovering AE30")
        p.discoverServices([BLEPrinter.serviceUUID])
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        connectWaiter?.resume(.failure(BLEError.failed("connect failed: \(error?.localizedDescription ?? "?")")))
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        log("disconnected\(error.map { ": \($0.localizedDescription)" } ?? "")")
        writeChar = nil; notifyChar = nil
        onDisconnect?()
        connectWaiter?.resume(.failure(BLEError.disconnected))
        let rs = replyWaiters; replyWaiters.removeAll()
        rs.forEach { $0.w.resume(.failure(BLEError.disconnected)) }
        let ps = pauseWaiters; pauseWaiters.removeAll()
        ps.forEach { $0.resume(.failure(BLEError.disconnected)) }
        let rw = readyWaiters; readyWaiters.removeAll()
        rw.forEach { $0.resume(.failure(BLEError.disconnected)) }
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == BLEPrinter.serviceUUID }) else {
            connectWaiter?.resume(.failure(BLEError.failed("service AE30 not found (services: \(p.services?.map { $0.uuid.uuidString } ?? []))")))
            return
        }
        p.discoverCharacteristics([BLEPrinter.writeUUID, BLEPrinter.notifyUUID], for: s)
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] {
            if ch.uuid == BLEPrinter.writeUUID { writeChar = ch }
            if ch.uuid == BLEPrinter.notifyUUID { notifyChar = ch }
        }
        guard writeChar != nil, let n = notifyChar else {
            connectWaiter?.resume(.failure(BLEError.missingCharacteristic)); return
        }
        p.setNotifyValue(true, for: n)
    }

    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if let e = error { log("notify enable failed: \(e.localizedDescription) — continuing without flow control") }
        connectWaiter?.resume(.success(()))
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let d = ch.value else { return }
        for pkt in parser.feed([UInt8](d)) { handle(pkt) }
    }

    public func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        let ws = readyWaiters; readyWaiters.removeAll()
        ws.forEach { $0.resume(.success(())) }
    }
}
