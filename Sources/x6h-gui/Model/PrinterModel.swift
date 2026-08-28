import SwiftUI
import X6HCore

@MainActor
final class PrinterModel: ObservableObject {
    static let shared = PrinterModel()

    enum State: Equatable {
        case disconnected, connecting, ready(String), printing(Double), error(String)
    }

    @Published private(set) var state: State = .disconnected
    @Published private(set) var lastStatus: String?
    @Published private(set) var firmware: String?
    @Published var log: [String] = []

    let printer = BLEPrinter()

    init() {
        printer.log = { [weak self] line in Task { @MainActor in self?.append("[ble] \(line)") } }
        printer.onDisconnect = { [weak self] in Task { @MainActor in
            guard let self else { return }
            if case .printing = self.state { self.state = .error("printer disconnected mid-job") } else { self.state = .disconnected }
        } }
    }

    var isBusy: Bool {
        switch state { case .connecting, .printing: return true; default: return false }
    }

    var isReady: Bool { if case .ready = state { return printer.isConnected }; return false }

    var errorMessage: String? { if case .error(let e) = state { return e }; return nil }
    func clearError() { if case .error = state { state = printer.isConnected ? .ready(printer.connectedName ?? "X6h") : .disconnected } }

    func append(_ s: String) {
        log.append(s)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    func connect() async {
        if isReady { return }
        state = .connecting
        do {
            try await printer.connect(target: nil, timeout: 8, powerOnTimeout: 120)   // the TCC prompt may sit there a while
            let name = printer.connectedName ?? "X6h"
            state = .ready(name)
            if let info = try? await printer.query(Commands.devInfo(), timeout: 1.5) {
                let ascii = String(bytes: info.payload.filter { $0 >= 0x20 && $0 < 0x7F }, encoding: .ascii) ?? ""
                firmware = ascii.drop(while: { !$0.isNumber }).isEmpty ? ascii : String(ascii.drop(while: { !$0.isNumber }))
            }
            await refreshStatus()
        } catch {
            state = .error("\(error)")
        }
    }

    func refreshStatus() async {
        guard printer.isConnected else { return }
        if let st = try? await printer.query(Commands.devState(), timeout: 2) {
            lastStatus = DeviceState(raw: st.payload).description
        }
    }

    /// `PrintSession` contract (shared with the CLI and the IPP command): state check → stream → trailing A3.
    func send(_ job: [[UInt8]]) async {
        if !isReady { await connect() }
        guard isReady else { return }
        let prior = state
        state = .printing(0)
        do {
            let st = try await PrintSession.send([job], on: printer,
                                                 log: { [weak self] s in Task { @MainActor in self?.append(s) } },
                                                 progress: { [weak self] p in Task { @MainActor in self?.state = .printing(p.fraction) } })
            if let st { lastStatus = st.description }
            state = prior
        } catch PrintSessionError.notReady(let st, _) {
            lastStatus = st.description
            state = .error("printer not ready: \(st)")
        } catch {
            state = .error("\(error)")
        }
    }

    func printCurrent(_ model: AppModel) async {
        guard let job = model.job else { return }
        await send(job)
    }

    func feed(lines: Int) async {
        await send([Commands.feed(UInt16(clamping: max(1, lines))), Commands.devState()])
    }
}
