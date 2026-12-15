import Darwin
import Foundation

/// The connected sockets are private to the launcher and its child.
@MainActor
final class DashboardChannel {
    private static let maximumFrameSize = 4 * 1024 * 1024
    private let io: DispatchIO
    private var received = Data()
    private var bytesQueued = 0
    private(set) var isClosed = false
    var onMessage: ((Data) throws -> Void)?
    var onClose: (() -> Void)?

    private static func configure(_ descriptor: Int32) throws {
        var enabled: Int32 = 1
        guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) >= 0,
              setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    // Owns the descriptor even if initialization fails.
    init(descriptor: Int32) throws {
        do {
            try Self.configure(descriptor)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
        let cleanup: @Sendable (Int32) -> Void = { _ in
            Darwin.close(descriptor)
        }
        io = DispatchIO(
            type: .stream, fileDescriptor: descriptor, queue: .global(qos: .utility), cleanupHandler: cleanup
        )
        io.setLimit(lowWater: 1)
    }

    func start() {
        io.read(offset: 0, length: Int.max, queue: .main) { [weak self] done, data, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if let data, !data.isEmpty {
                    self.receive(Data(data))
                }
                if done || error != 0 { self.close() }
            }
        }
    }

    @discardableResult
    func send(_ message: some Encodable) -> Bool {
        guard !isClosed else { return false }
        guard var frame = try? JSONEncoder().encode(message),
              frame.count < Self.maximumFrameSize,
              bytesQueued + frame.count < 2 * Self.maximumFrameSize else {
            close()
            return false
        }
        frame.append(0x0a)
        let count = frame.count
        bytesQueued += count
        let bytes = frame.withUnsafeBytes { DispatchData(bytes: $0) }
        io.write(offset: 0, data: bytes, queue: .main) { [weak self] done, _, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if error != 0 { self.close() }
                if done { self.bytesQueued -= count }
            }
        }
        return true
    }

    private func clear() {
        received = Data()
        onMessage = nil
        io.close(flags: .stop)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        clear()
        let handler = onClose
        onClose = nil
        handler?()
    }

    private func receive(_ bytes: Data) {
        received.append(bytes)
        while let newline = received.firstIndex(of: 0x0a) {
            let frameLength = received.distance(from: received.startIndex, to: newline)
            guard frameLength < Self.maximumFrameSize, frameLength > 0 else { close(); return }
            let message = Data(received.prefix(frameLength))
            received.removeFirst(frameLength + 1)
            do {
                try onMessage?(message)
            } catch {
                close()
            }
            if isClosed { return }
        }
        if received.count >= Self.maximumFrameSize { close() }
    }
}
