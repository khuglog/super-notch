import Foundation

// MARK: - Chạy tiến trình có giới hạn thời gian

struct ProcessOutput {
    var stdout: Data
    var stderr: Data
    var status: Int32
    var timedOut: Bool

    var stdoutString: String { String(data: stdout, encoding: .utf8) ?? "" }
    var stderrString: String { String(data: stderr, encoding: .utf8) ?? "" }
}

/// Gom dữ liệu của một đường ống ngay khi nó đến, để tiến trình con không bao giờ bị kẹt vì đường ống đầy.
final class PipeCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let eof = DispatchSemaphore(value: 0)

    func attach(_ handle: FileHandle) {
        handle.readabilityHandler = { [self] h in
            let chunk = h.availableData
            if chunk.isEmpty {
                h.readabilityHandler = nil
                eof.signal()
            } else {
                lock.lock()
                data.append(chunk)
                lock.unlock()
            }
        }
    }

    /// Chờ đến khi đường ống đóng (hết dữ liệu) hoặc quá hạn. Trả về `true` nếu đã đọc hết.
    func waitForEOF(until deadline: DispatchTime) -> Bool {
        eof.wait(timeout: deadline) == .success
    }

    func detach(_ handle: FileHandle) {
        handle.readabilityHandler = nil
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

enum ProcessRunner {
    /// Chạy một chương trình, đọc stdout và stderr đồng thời, tắt hẳn nếu quá `timeout` giây.
    /// Chặn luồng đang gọi: chỉ gọi từ hàng đợi nền, không gọi từ luồng chính.
    nonisolated static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        drainGrace: TimeInterval = 1.0
    ) throws -> ProcessOutput {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice

        let out = PipeCollector()
        let err = PipeCollector()
        out.attach(outPipe.fileHandleForReading)
        err.attach(errPipe.fileHandleForReading)

        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do {
            try p.run()
        } catch {
            out.detach(outPipe.fileHandleForReading)
            err.detach(errPipe.fileHandleForReading)
            throw error
        }
        // Bản sao đầu ghi của app phải đóng thì đầu đọc mới thấy hết dữ liệu.
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(p.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 2)
            }
        }

        // Tiến trình cháu có thể còn giữ đường ống: chỉ chờ thêm một lúc ngắn rồi lấy phần đã đọc được.
        let deadline = DispatchTime.now() + drainGrace
        _ = out.waitForEOF(until: deadline)
        _ = err.waitForEOF(until: deadline)
        out.detach(outPipe.fileHandleForReading)
        err.detach(errPipe.fileHandleForReading)
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()

        return ProcessOutput(
            stdout: out.snapshot(),
            stderr: err.snapshot(),
            status: p.isRunning ? -1 : p.terminationStatus,
            timedOut: timedOut
        )
    }
}
