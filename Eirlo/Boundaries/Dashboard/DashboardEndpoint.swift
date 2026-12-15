import Darwin
import Foundation

/// Each launch gets a private directory and accepts only the PID returned by Launch Services.
@MainActor
final class DashboardListener {
    private let directory: String
    let path: String
    private var descriptor: Int32
    private var source: DispatchSourceRead?

    init() throws {
        var template = Array("/tmp/eirlo-dashboard.XXXXXX".utf8CString)
        guard mkdtemp(&template) != nil else { throw DashboardSocket.lastError }
        directory = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        path = directory + "/socket"
        descriptor = -1
        do {
            descriptor = try DashboardSocket.open()
            try DashboardSocket.withAddress(path) { address, size in
                guard bind(descriptor, address, size) == 0 else { throw DashboardSocket.lastError }
            }
            guard listen(descriptor, 4) == 0,
                  fcntl(descriptor, F_SETFL, O_NONBLOCK) >= 0 else { throw DashboardSocket.lastError }
        } catch {
            close()
            throw error
        }
    }

    func accept(from pid: pid_t, onConnection: @escaping (DashboardChannel) -> Void) {
        let socket = descriptor
        guard socket >= 0, source == nil else { return }
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .main)
        source.setCancelHandler { Darwin.close(socket) }
        source.setEventHandler { [weak self] in
            guard let self, self.descriptor == socket else { return }
            for _ in 0..<8 {
                let peer = Darwin.accept(socket, nil, nil)
                guard peer >= 0 else { return }
                guard DashboardSocket.isPeer(peer, pid: pid) else {
                    Darwin.close(peer)
                    continue
                }
                // An accepted socket may inherit O_NONBLOCK; DispatchIO manages it from here.
                if let channel = try? DashboardChannel(descriptor: peer) {
                    self.close()
                    onConnection(channel)
                    return
                }
            }
        }
        self.source = source
        source.resume()
    }

    func close() {
        guard descriptor >= 0 else {
            rmdir(directory)
            return
        }
        let socket = descriptor
        descriptor = -1
        if let source {
            source.cancel()
            self.source = nil
        } else {
            Darwin.close(socket)
        }
        unlink(path)
        rmdir(directory)
    }
}

enum DashboardSocket {
    static var lastError: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    static func open() throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw lastError }
        guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) >= 0 else {
            let error = lastError
            Darwin.close(descriptor)
            throw error
        }
        return descriptor
    }

    static func withAddress<T>(
        _ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T
    ) throws -> T {
        var address = sockaddr_un()
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let bytes = path.utf8CString
        guard !path.utf8.contains(0), bytes.count <= capacity else { throw POSIXError(.ENAMETOOLONG) }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size - capacity + bytes.count)
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            bytes.withUnsafeBytes { buffer.copyBytes(from: $0) }
        }
        return try withUnsafePointer(to: &address) {
            try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { try body($0, length) }
        }
    }

    static func isPeer(_ descriptor: Int32, pid: pid_t) -> Bool {
        var peerPID: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(descriptor, &uid, &gid) == 0 && uid == geteuid()
            && getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &peerPID, &length) == 0 && peerPID == pid
    }

    @MainActor
    static func connectFromArguments() throws -> DashboardChannel {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--dashboard-endpoint"),
              index + 2 < arguments.count, let pid = pid_t(arguments[index + 2]), pid > 0 else {
            throw POSIXError(.ENOTCONN)
        }
        return try connect(to: arguments[index + 1], owner: pid)
    }

    @MainActor
    static func connect(to path: String, owner: pid_t) throws -> DashboardChannel {
        let descriptor = try open()
        do {
            try withAddress(path) { address, size in
                guard Darwin.connect(descriptor, address, size) == 0 else { throw lastError }
            }
            guard isPeer(descriptor, pid: owner) else { throw POSIXError(.EACCES) }
        } catch {
            Darwin.close(descriptor)
            throw error
        }
        return try DashboardChannel(descriptor: descriptor)
    }
}
