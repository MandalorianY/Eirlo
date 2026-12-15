import Darwin
import Foundation
import SMCFanKit
import SMCKit

// A separate executable, never embedded in Eirlo. No physical SMC is opened.
let arguments = CommandLine.arguments
guard arguments.count >= 3 else { exit(EX_USAGE) }

final class FileBackedFanHardware: HelperFanHardware {
    let modeKeyFormat = "F%dmd"
    let ftstAvailable: Bool
    private let directory: URL
    private var stateURL: URL { directory.appendingPathComponent("hardware.plist") }

    init(directory: URL) throws {
        self.directory = directory
        let data = try Data(contentsOf: directory.appendingPathComponent("hardware.plist"))
        let keys = try PropertyListDecoder().decode([String: [UInt8]].self, from: data)
        ftstAvailable = keys[SMCFanKey.forceTest] != nil
    }

    func readKey(_ key: String) throws -> (bytes: [UInt8], size: UInt32) {
        let fanDelay = directory.appendingPathComponent("delay-\(key.prefix(2))")
        if FileManager.default.fileExists(atPath: fanDelay.path) {
            try FileManager.default.removeItem(at: fanDelay)
            Thread.sleep(forTimeInterval: 2)
        }
        let delay = directory.appendingPathComponent("delay")
        if FileManager.default.fileExists(atPath: delay.path) {
            try FileManager.default.removeItem(at: delay)
            try Data().write(to: directory.appendingPathComponent("blocked"))
            Thread.sleep(forTimeInterval: 21)
        }
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent("hang").path) {
            try Data().write(to: directory.appendingPathComponent("blocked"))
            while true { Thread.sleep(forTimeInterval: 1) }
        }
        let keys = try PropertyListDecoder().decode([String: [UInt8]].self, from: Data(contentsOf: stateURL))
        guard let bytes = keys[key] else { throw POSIXError(.ENOENT) }
        return (bytes, UInt32(bytes.count))
    }

    func writeKey(_ key: String, bytes: [UInt8]) throws {
        if key.hasSuffix("md"), bytes == [0],
           FileManager.default.fileExists(atPath: directory.appendingPathComponent("reject-restore").path) {
            throw POSIXError(.EIO)
        }
        if key.hasSuffix("Tg"), bytes != [0, 0, 0, 0],
           FileManager.default.fileExists(atPath: directory.appendingPathComponent("reject-target").path) {
            throw POSIXError(.EIO)
        }
        var keys = try PropertyListDecoder().decode([String: [UInt8]].self, from: Data(contentsOf: stateURL))
        if key.hasSuffix("md"), bytes == [1], keys[SMCFanKey.forceTest] == [0] {
            throw POSIXError(.EIO)
        }
        keys[key] = bytes
        try PropertyListEncoder().encode(keys).write(to: stateURL, options: .atomic)
        let isManual = key.hasSuffix("md") && bytes == [1]
        let isTarget = key.hasSuffix("Tg") && bytes != [0, 0, 0, 0]
        let pause = isManual ? "pause-after-manual" : "pause-after-target"
        if (isTarget || isManual),
           FileManager.default.fileExists(atPath: directory.appendingPathComponent(pause).path) {
            raise(SIGSTOP)
        }
    }

    func resetFanControl() throws {
        try writeKey(SMCFanKey.forceTest, bytes: [0])
    }
}

if arguments[1] == "serve" {
    guard arguments.count == 7 else { exit(EX_USAGE) }
    let directory = URL(fileURLWithPath: arguments[3])
    let watchdogArguments = [WatchdogProtocol.argument, arguments[5]]
    let expectedWatchdogCDHash = arguments[6]
    try String(getpid()).write(to: directory.appendingPathComponent("helper.pid"), atomically: true, encoding: .utf8)
    EirloFanControlService(
        requirement: arguments[4], localUserID: getuid(),
        listener: NSXPCListener(machServiceName: arguments[2]),
        recoveryJournal: FanRecoveryJournal(url: directory.appendingPathComponent("journal.plist")),
        maintenanceMarker: directory.appendingPathComponent("maintenance"),
        hardwareFactory: { try FileBackedFanHardware(directory: directory) },
        processWatchdogFactory: {
            if watchdogArguments[1] == "production" {
                return try HelperProcessWatchdog.start(
                    arguments: watchdogArguments, expectedCDHash: expectedWatchdogCDHash, isResponsive: $0
                )
            }
            return try HelperProcessWatchdog.start(
                arguments: watchdogArguments, interval: 0.1, responseTimeout: 1,
                expectedCDHash: expectedWatchdogCDHash, isResponsive: $0
            )
        }
    ).run()
}

final class Reply: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: String?
    func complete(_ result: String) {
        lock.withLock {
            guard self.result == nil else { return }
            self.result = result
            semaphore.signal()
        }
    }
    func wait() -> String {
        guard semaphore.wait(timeout: .now() + 8) == .success else { return "FAIL timeout" }
        return lock.withLock { result ?? "FAIL missing reply" }
    }
}

guard arguments[1] == "client", arguments.count == 3 else { exit(EX_USAGE) }
let connection = NSXPCConnection(machServiceName: arguments[2])
connection.remoteObjectInterface = NSXPCInterface(with: EirloFanHelperProtocol.self)
connection.resume()
while let line = readLine() {
    let command = line.split(separator: " ").map(String.init)
    let reply = Reply()
    guard let helper = connection.remoteObjectProxyWithErrorHandler({ error in
        reply.complete("FAIL \(error.localizedDescription)")
    }) as? EirloFanHelperProtocol else { exit(EXIT_FAILURE) }
    let completion: @Sendable (Bool, String?) -> Void = {
        reply.complete($0 ? "OK" : "FAIL \($1 ?? "command")")
    }
    if command.first == "ping" {
        helper.ping(reply: completion)
    } else if command.count == 3, command[0] == "manual",
              let index = Int(command[1]), let rpm = Double(command[2]) {
        helper.setFanRPM(index, rpm: rpm, reply: completion)
    } else if command.count == 2, command[0] == "automatic", let index = Int(command[1]) {
        helper.setFanAutomatic(index, reply: completion)
    } else { exit(EX_USAGE) }
    print(reply.wait())
    fflush(nil)
}
connection.invalidate()
