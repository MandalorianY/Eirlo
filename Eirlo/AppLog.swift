import Foundation
import OSLog

enum AppLog {
    static let subsystem = Bundle.main.bundleIdentifier ?? "io.pelagia.eirlo"

    static let lifecycle = Logger(subsystem: subsystem, category: "Lifecycle")
    static let dashboard = Logger(subsystem: subsystem, category: "Dashboard")
    static let hardware = Logger(subsystem: subsystem, category: "Hardware")
    static let persistence = Logger(subsystem: subsystem, category: "Persistence")
    static let settings = Logger(subsystem: subsystem, category: "Settings")

    static let sessionID = UUID().uuidString

    static func errorType(_ error: any Error) -> String {
        String(reflecting: type(of: error))
    }
}
