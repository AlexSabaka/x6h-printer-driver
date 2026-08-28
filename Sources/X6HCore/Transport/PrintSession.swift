import Foundation

/// Bytes streamed so far for one block of a print session.
public struct PrintProgress {
    public let block: Int        // 1-based
    public let blocks: Int
    public let done: Int         // bytes sent in this block
    public let total: Int
    public var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }
}

public enum PrintSessionError: Error, CustomStringConvertible {
    case notReady(DeviceState, block: Int)
    public var description: String {
        switch self {
        case .notReady(let st, let block):
            return block == 1 ? "printer not ready: \(st)" : "printer not ready before block \(block): \(st)"
        }
    }
}

/// The one print contract shared by the CLI, the app and the IPP command:
/// state check → stream → wait for the trailing 0xA3 (the printer answers it only once everything
/// queued before it has been printed) → short settle. Several blocks reuse one connection.
public enum PrintSession {
    /// A3 right after (re)connecting is occasionally ignored while the printer finishes its previous job.
    public static func queryState(_ p: BLEPrinter, retries: Int = 4, timeout: TimeInterval = 2, gap: TimeInterval = 0.7) async throws -> DeviceState {
        var lastError: Error = BLEError.timeout("no reply to 0xA3")
        for attempt in 1 ... max(1, retries) {
            do { return DeviceState(raw: try await p.query(Commands.devState(), timeout: timeout).payload) } catch {
                lastError = error
                if attempt < retries { try? await Task.sleep(nanoseconds: UInt64(gap * 1e9)) }
            }
        }
        throw lastError
    }

    /// How long to wait for the completion reply: ~11 s for 800 lines, plus slack.
    public static func completionBudget(packets: Int) -> TimeInterval { 20.0 + Double(packets) * 0.05 }

    /// Stream `blocks` on an already-connected printer. The first block insists on a status reply; later
    /// ones only refuse when a reply arrives and says "not ready". A missing completion reply is logged, not
    /// thrown (the block was fully sent). `completed` fires after each block's A3 (or its timeout).
    /// Returns the last completion state seen.
    @discardableResult
    public static func send(_ blocks: [[[UInt8]]], on p: BLEPrinter,
                            log: @escaping (String) -> Void = { _ in },
                            progress: ((PrintProgress) -> Void)? = nil,
                            completed: ((Int, DeviceState?) -> Void)? = nil) async throws -> DeviceState? {
        var last: DeviceState?
        let many = blocks.count > 1
        for (i, job) in blocks.enumerated() {
            let n = i + 1
            if i == 0 {
                let st = try await queryState(p)
                log("printer state: \(st)")
                if !st.ok { throw PrintSessionError.notReady(st, block: n) }
            } else if let st = try? await queryState(p, retries: 2), !st.ok {
                throw PrintSessionError.notReady(st, block: n)
            }
            let t0 = Date()
            let mark = p.replyCount
            try await p.send(job) { done, total in
                progress?(PrintProgress(block: n, blocks: blocks.count, done: done, total: total))
            }
            let tag = many ? "block \(n)/\(blocks.count) " : ""
            log("\(tag)sent in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, printing…")
            let budget = completionBudget(packets: job.count)
            do {
                let r = try await p.waitForReply(cmd: Cmd.devState.rawValue, after: mark, timeout: budget)
                let st = DeviceState(raw: r.payload)
                last = st
                log("\(tag)done in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s: \(st)")
                completed?(n, st)
            } catch BLEError.timeout {
                // Only a silent printer is tolerated: the bytes are in its buffer and it usually finishes anyway.
                log("warning: \(tag)no completion reply within \(Int(budget)) s — the printer may still be finishing; job was fully sent")
                completed?(n, nil)
            }
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        return last
    }

    /// Connect → send → disconnect, for one-shot callers (CLI-less contexts such as the IPP command).
    @discardableResult
    public static func run(_ blocks: [[[UInt8]]], target: String? = nil,
                           connectTimeout: TimeInterval = 10, powerOnTimeout: TimeInterval = 5,
                           printer: BLEPrinter = BLEPrinter(),
                           log: @escaping (String) -> Void = { _ in },
                           progress: ((PrintProgress) -> Void)? = nil,
                           completed: ((Int, DeviceState?) -> Void)? = nil) async throws -> DeviceState? {
        try await printer.connect(target: target, timeout: connectTimeout, powerOnTimeout: powerOnTimeout)
        defer { printer.disconnect() }
        return try await send(blocks, on: printer, log: log, progress: progress, completed: completed)
    }
}
