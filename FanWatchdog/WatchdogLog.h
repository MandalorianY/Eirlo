#include <os/log.h>

static inline void logWatchdogTimeout(void) {
    os_log_t log = os_log_create("io.pelagia.eirlo", "FanHelper");
    os_log_fault(log, "Helper stopped making hardware progress; forcing launchd recovery");
}
