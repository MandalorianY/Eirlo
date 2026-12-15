import Darwin

let arguments = CommandLine.arguments
guard arguments.count == 2, arguments[1] == WatchdogProtocol.argument else { _exit(EX_USAGE) }
WatchdogMonitor.watchParent()
