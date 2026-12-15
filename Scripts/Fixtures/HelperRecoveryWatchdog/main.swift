import Darwin

let arguments = CommandLine.arguments
guard arguments.count == 3, arguments[1] == WatchdogProtocol.argument else { _exit(EX_USAGE) }
WatchdogMonitor.watchParent(timeout: arguments[2] == "production" ? WatchdogProtocol.hangTimeout : 3)
