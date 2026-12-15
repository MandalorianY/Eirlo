import Darwin

enum WatchdogMonitor {
    static func watchParent(timeout: Double = WatchdogProtocol.hangTimeout) -> Never {
        let parent = getppid()
        var socketType: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard parent > 1,
              getsockopt(STDIN_FILENO, SOL_SOCKET, SO_TYPE, &socketType, &length) == 0,
              socketType == SOCK_STREAM else { _exit(EX_USAGE) }
        var lastHealthy = uptime()
        while getppid() == parent {
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let remaining = max(0, timeout - (uptime() - lastHealthy))
            let result = poll(&descriptor, 1, Int32((remaining * 1_000).rounded(.up)))
            if result < 0 {
                if errno == EINTR { continue }
                _exit(EXIT_FAILURE)
            }
            if result > 0 {
                var byte: UInt8 = 0
                let count = recv(STDIN_FILENO, &byte, 1, 0)
                // EOF means the helper disarmed the watchdog or exited.
                if count == 0 { _exit(EXIT_SUCCESS) }
                if count < 0, errno == EINTR || errno == EAGAIN { continue }
                guard count == 1, byte <= 1 else { _exit(EXIT_FAILURE) }
                if byte == 1 { lastHealthy = uptime() }
                byte = 1
                guard send(STDIN_FILENO, &byte, 1, 0) == 1 else { _exit(EXIT_SUCCESS) }
            }
            if uptime() - lastHealthy >= timeout {
                // Never signal a recycled PID after the original parent exits.
                if getppid() == parent {
                    logWatchdogTimeout()
                    kill(parent, SIGKILL)
                }
                _exit(EXIT_FAILURE)
            }
        }
        _exit(EXIT_SUCCESS)
    }

    private static func uptime() -> Double {
        // Uptime pauses during system sleep, so sleep does not count as a hang.
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }
}
