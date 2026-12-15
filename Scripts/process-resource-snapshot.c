#include <errno.h>
#include <inttypes.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>

typedef struct {
    uint64_t user_time_ns;
    uint64_t system_time_ns;
    uint64_t package_idle_wakeups;
    uint64_t interrupt_wakeups;
    uint64_t disk_read_bytes;
    uint64_t disk_write_bytes;
    uint64_t logical_writes;
    uint64_t resident_bytes;
    uint64_t physical_footprint_bytes;
    uint64_t lifetime_max_physical_footprint_bytes;
    uint64_t qos_background_ns;
    uint64_t qos_utility_ns;
    uint64_t energy_nj;
    int flavor;
} process_snapshot;

static uint64_t mach_ticks_to_nanoseconds(uint64_t ticks) {
    static mach_timebase_info_data_t timebase = {0};
    if (timebase.denom == 0 && mach_timebase_info(&timebase) != KERN_SUCCESS) {
        fputs("mach_timebase_info failed\n", stderr);
        exit(70);
    }
    const __uint128_t scaled = (__uint128_t)ticks * timebase.numer / timebase.denom;
    if (scaled > UINT64_MAX) {
        fputs("Mach absolute time overflow\n", stderr);
        exit(70);
    }
    return (uint64_t)scaled;
}

static uint64_t clock_nanoseconds(clockid_t clock_id) {
    struct timespec value;
    if (clock_gettime(clock_id, &value) != 0) {
        perror("clock_gettime");
        exit(70);
    }
    return ((uint64_t)value.tv_sec * UINT64_C(1000000000)) + (uint64_t)value.tv_nsec;
}

static int read_snapshot(int pid, process_snapshot *snapshot) {
    struct rusage_info_v6 current = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&current) == 0) {
        snapshot->user_time_ns = mach_ticks_to_nanoseconds(current.ri_user_time);
        snapshot->system_time_ns = mach_ticks_to_nanoseconds(current.ri_system_time);
        snapshot->package_idle_wakeups = current.ri_pkg_idle_wkups;
        snapshot->interrupt_wakeups = current.ri_interrupt_wkups;
        snapshot->disk_read_bytes = current.ri_diskio_bytesread;
        snapshot->disk_write_bytes = current.ri_diskio_byteswritten;
        snapshot->logical_writes = current.ri_logical_writes;
        snapshot->resident_bytes = current.ri_resident_size;
        snapshot->physical_footprint_bytes = current.ri_phys_footprint;
        snapshot->lifetime_max_physical_footprint_bytes = current.ri_lifetime_max_phys_footprint;
        snapshot->qos_background_ns = mach_ticks_to_nanoseconds(current.ri_cpu_time_qos_background);
        snapshot->qos_utility_ns = mach_ticks_to_nanoseconds(current.ri_cpu_time_qos_utility);
        snapshot->energy_nj = current.ri_energy_nj;
        snapshot->flavor = RUSAGE_INFO_V6;
        return 0;
    }

    const int first_error = errno;
    struct rusage_info_v4 fallback = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&fallback) == 0) {
        snapshot->user_time_ns = mach_ticks_to_nanoseconds(fallback.ri_user_time);
        snapshot->system_time_ns = mach_ticks_to_nanoseconds(fallback.ri_system_time);
        snapshot->package_idle_wakeups = fallback.ri_pkg_idle_wkups;
        snapshot->interrupt_wakeups = fallback.ri_interrupt_wkups;
        snapshot->disk_read_bytes = fallback.ri_diskio_bytesread;
        snapshot->disk_write_bytes = fallback.ri_diskio_byteswritten;
        snapshot->logical_writes = fallback.ri_logical_writes;
        snapshot->resident_bytes = fallback.ri_resident_size;
        snapshot->physical_footprint_bytes = fallback.ri_phys_footprint;
        snapshot->lifetime_max_physical_footprint_bytes = fallback.ri_lifetime_max_phys_footprint;
        snapshot->qos_background_ns = mach_ticks_to_nanoseconds(fallback.ri_cpu_time_qos_background);
        snapshot->qos_utility_ns = mach_ticks_to_nanoseconds(fallback.ri_cpu_time_qos_utility);
        snapshot->energy_nj = 0;
        snapshot->flavor = RUSAGE_INFO_V4;
        return 0;
    }

    errno = first_error;
    return -1;
}

static void print_header(void) {
    puts("wall_time_ns,monotonic_time_ns,pid,rusage_flavor,user_time_ns,system_time_ns,"
         "package_idle_wakeups,interrupt_wakeups,disk_read_bytes,disk_write_bytes,"
         "logical_writes,resident_bytes,physical_footprint_bytes,"
         "lifetime_max_physical_footprint_bytes,qos_background_ns,qos_utility_ns,energy_nj");
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--header") == 0) {
        print_header();
        return 0;
    }

    if (argc != 2) {
        fprintf(stderr, "Usage: %s <pid> | --header\n", argv[0]);
        return 64;
    }

    char *end = NULL;
    errno = 0;
    const long parsed_pid = strtol(argv[1], &end, 10);
    if (errno != 0 || end == argv[1] || *end != '\0' || parsed_pid <= 0 || parsed_pid > INT32_MAX) {
        fprintf(stderr, "Invalid pid: %s\n", argv[1]);
        return 64;
    }

    process_snapshot snapshot = {0};
    if (read_snapshot((int)parsed_pid, &snapshot) != 0) {
        fprintf(stderr, "proc_pid_rusage(%ld): %s\n", parsed_pid, strerror(errno));
        return 69;
    }

    printf("%" PRIu64 ",%" PRIu64 ",%ld,%d,%" PRIu64 ",%" PRIu64 ",%" PRIu64
           ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64
           ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 "\n",
           clock_nanoseconds(CLOCK_REALTIME),
           clock_nanoseconds(CLOCK_MONOTONIC_RAW),
           parsed_pid,
           snapshot.flavor,
           snapshot.user_time_ns,
           snapshot.system_time_ns,
           snapshot.package_idle_wakeups,
           snapshot.interrupt_wakeups,
           snapshot.disk_read_bytes,
           snapshot.disk_write_bytes,
           snapshot.logical_writes,
           snapshot.resident_bytes,
           snapshot.physical_footprint_bytes,
           snapshot.lifetime_max_physical_footprint_bytes,
           snapshot.qos_background_ns,
           snapshot.qos_utility_ns,
           snapshot.energy_nj);
    return 0;
}
