#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import json
import math
import platform
import re
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from statistics import fmean
from typing import Any


NANOSECONDS_PER_SECOND = 1_000_000_000
BYTES_PER_MIB = 1024 * 1024


@dataclass(frozen=True)
class Interval:
    bucket: int
    duration_seconds: float
    cpu_ms: float
    package_idle_wakeups: int
    interrupt_wakeups: int


def parse_arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Summarize a Eirlo background benchmark.")
    parser.add_argument("--samples", type=Path, required=True)
    parser.add_argument("--policy", type=Path, required=True)
    parser.add_argument("--scenario", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--pid", type=int, required=True)
    parser.add_argument("--warmup-seconds", type=int, required=True)
    parser.add_argument("--requested-duration-seconds", type=int, required=True)
    parser.add_argument("--sample-interval-seconds", type=int, required=True)
    parser.add_argument("--process-command", required=True)
    parser.add_argument("--build-kind", choices=("release", "non-release", "unknown"), required=True)
    parser.add_argument("--battery-status-file", type=Path, required=True)
    parser.add_argument("--assertions-before", type=Path, required=True)
    parser.add_argument("--assertions-after", type=Path, required=True)
    parser.add_argument("--related-samples", type=Path)
    parser.add_argument("--related-pid", type=int)
    parser.add_argument("--related-process-command")
    return parser.parse_args()


def load_samples(path: Path) -> list[dict[str, int]]:
    with path.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle)
        rows = [{key: int(value) for key, value in row.items()} for row in reader]
    if len(rows) < 2:
        raise ValueError("The benchmark needs at least two process snapshots.")

    expected_pid = rows[0]["pid"]
    previous = rows[0]
    cumulative_fields = (
        "user_time_ns",
        "system_time_ns",
        "package_idle_wakeups",
        "interrupt_wakeups",
        "disk_read_bytes",
        "disk_write_bytes",
        "logical_writes",
        "qos_background_ns",
        "qos_utility_ns",
        "energy_nj",
    )
    for row in rows[1:]:
        if row["pid"] != expected_pid:
            raise ValueError("The sampled PID changed during the benchmark.")
        if row["monotonic_time_ns"] <= previous["monotonic_time_ns"]:
            raise ValueError("Snapshot timestamps are not strictly increasing.")
        for field in cumulative_fields:
            if row[field] < previous[field]:
                raise ValueError(f"Cumulative counter {field} moved backwards.")
        previous = row
    return rows


def delta(first: dict[str, int], last: dict[str, int], field: str) -> int:
    return last[field] - first[field]


def percentile(values: list[float], percentile_value: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    rank = max(1, math.ceil((percentile_value / 100.0) * len(ordered)))
    return ordered[rank - 1]


def parse_process_cpu_time(value: str) -> float:
    days = 0
    time_value = value.strip()
    if "-" in time_value:
        day_text, time_value = time_value.split("-", 1)
        days = int(day_text)
    fields = time_value.split(":")
    if len(fields) == 3:
        hours, minutes, seconds = fields
    elif len(fields) == 2:
        hours = "0"
        minutes, seconds = fields
    else:
        raise ValueError(f"Unsupported process CPU time: {value!r}")
    return days * 86_400 + int(hours) * 3_600 + int(minutes) * 60 + float(seconds)


def load_related_metrics(path: Path, duration_seconds: float) -> dict[str, Any]:
    with path.open(newline="", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle))
    running_rows = [row for row in rows if row["status"] == "running"]
    if not running_rows:
        return {
            "sample_count": len(rows),
            "running_sample_count": 0,
            "exited_during_measurement": True,
            "cpu_ms": None,
            "cpu_ms_per_minute": None,
            "average_cpu_percent": None,
            "average_sampled_cpu_percent": None,
            "average_rss_mib": None,
            "maximum_rss_mib": None,
        }

    cpu_seconds = max(
        0,
        parse_process_cpu_time(running_rows[-1]["cpu_time"])
        - parse_process_cpu_time(running_rows[0]["cpu_time"]),
    )
    rss_values = [int(row["rss_kib"]) / 1024 for row in running_rows]
    sampled_cpu = [float(row["cpu_percent"]) for row in running_rows]
    return {
        "sample_count": len(rows),
        "running_sample_count": len(running_rows),
        "exited_during_measurement": rows[-1]["status"] != "running",
        "cpu_ms": cpu_seconds * 1_000,
        "cpu_ms_per_minute": cpu_seconds * 1_000 * 60 / duration_seconds,
        "average_cpu_percent": cpu_seconds * 100 / duration_seconds,
        "average_sampled_cpu_percent": fmean(sampled_cpu),
        "average_rss_mib": fmean(rss_values),
        "maximum_rss_mib": max(rss_values),
    }


def build_minute_buckets(rows: list[dict[str, int]]) -> list[dict[str, float | int]]:
    start_ns = rows[0]["monotonic_time_ns"]
    intervals: list[Interval] = []
    for previous, current in zip(rows, rows[1:]):
        elapsed_ns = current["monotonic_time_ns"] - start_ns
        bucket = max(0, int(max(0, elapsed_ns - 1) / (60 * NANOSECONDS_PER_SECOND)))
        duration_seconds = (
            current["monotonic_time_ns"] - previous["monotonic_time_ns"]
        ) / NANOSECONDS_PER_SECOND
        cpu_ms = (
            delta(previous, current, "user_time_ns")
            + delta(previous, current, "system_time_ns")
        ) / 1_000_000
        intervals.append(
            Interval(
                bucket=bucket,
                duration_seconds=duration_seconds,
                cpu_ms=cpu_ms,
                package_idle_wakeups=delta(previous, current, "package_idle_wakeups"),
                interrupt_wakeups=delta(previous, current, "interrupt_wakeups"),
            )
        )

    grouped: dict[int, dict[str, float | int]] = {}
    for interval in intervals:
        item = grouped.setdefault(
            interval.bucket,
            {
                "minute": interval.bucket + 1,
                "duration_seconds": 0.0,
                "cpu_ms": 0.0,
                "package_idle_wakeups": 0,
                "interrupt_wakeups": 0,
            },
        )
        item["duration_seconds"] = float(item["duration_seconds"]) + interval.duration_seconds
        item["cpu_ms"] = float(item["cpu_ms"]) + interval.cpu_ms
        item["package_idle_wakeups"] = (
            int(item["package_idle_wakeups"]) + interval.package_idle_wakeups
        )
        item["interrupt_wakeups"] = int(item["interrupt_wakeups"]) + interval.interrupt_wakeups

    buckets: list[dict[str, float | int]] = []
    for _, item in sorted(grouped.items()):
        duration = float(item["duration_seconds"])
        scale = 60.0 / duration
        item["cpu_ms_per_minute"] = float(item["cpu_ms"]) * scale
        item["package_idle_wakeups_per_minute"] = float(item["package_idle_wakeups"]) * scale
        item["interrupt_wakeups_per_minute"] = float(item["interrupt_wakeups"]) * scale
        buckets.append(item)
    return buckets


def assertion_hits(path: Path, pid: int) -> list[str]:
    pattern = re.compile(rf"\bpid\s+{pid}\(")
    if not path.exists():
        return []
    return [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if pattern.search(line)]


def write_bucket_csv(path: Path, buckets: list[dict[str, float | int]]) -> None:
    fieldnames = (
        "minute",
        "duration_seconds",
        "cpu_ms",
        "cpu_ms_per_minute",
        "package_idle_wakeups",
        "package_idle_wakeups_per_minute",
        "interrupt_wakeups",
        "interrupt_wakeups_per_minute",
    )
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for bucket in buckets:
            writer.writerow({field: bucket[field] for field in fieldnames})


def metric_check(name: str, actual: float | int, limit: float | int) -> dict[str, Any]:
    return {
        "name": name,
        "actual": actual,
        "limit": limit,
        "operator": "<=",
        "passed": actual <= limit,
    }


def render_markdown(summary: dict[str, Any]) -> str:
    metrics = summary["metrics"]
    validity = summary["validity"]
    result = summary["result"]
    lines = [
        "# Eirlo background benchmark",
        "",
        f"**{result['status'].upper()}** — {summary['scenario']} "
        f"({validity['classification']}, {metrics['duration_seconds']:.1f} s measured)",
        "",
        "| Metric | Result |",
        "| --- | ---: |",
        f"| CPU | {metrics['cpu_ms_per_minute']:.3f} ms/min |",
        f"| Average CPU | {metrics['average_cpu_percent']:.5f}% of one core |",
        f"| Package-idle wakeups | {metrics['package_idle_wakeups_per_minute']:.3f}/min |",
        f"| Interrupt wakeups | {metrics['interrupt_wakeups_per_minute']:.3f}/min |",
        f"| Disk reads | {metrics['disk_read_bytes']} bytes |",
        f"| Disk writes | {metrics['disk_write_bytes']} bytes |",
        f"| Average resident set (RSS) | {metrics['average_resident_set_mib']:.2f} MiB |",
        f"| Maximum resident set (RSS) | {metrics['maximum_resident_set_mib']:.2f} MiB |",
        f"| Average physical footprint | {metrics['average_physical_footprint_mib']:.2f} MiB |",
        f"| Maximum physical footprint | {metrics['maximum_physical_footprint_mib']:.2f} MiB |",
    ]
    if metrics["average_power_mw"] is not None:
        lines.append(f"| Kernel energy estimate | {metrics['average_power_mw']:.3f} mW |")

    related_process = summary.get("related_process")
    if related_process:
        related = related_process["metrics"]
        lines.extend(["", "## Related process", ""])
        lines.append(
            f"PID {related_process['pid']} — `{related_process['command']}`"
        )
        lines.extend(["", "| Metric | Result |", "| --- | ---: |"])
        if related["cpu_ms_per_minute"] is None:
            lines.append("| CPU | unavailable (process was not resident) |")
        else:
            lines.extend([
                f"| CPU | {related['cpu_ms_per_minute']:.3f} ms/min |",
                f"| Average CPU | {related['average_cpu_percent']:.5f}% of one core |",
                f"| Average sampled CPU | {related['average_sampled_cpu_percent']:.5f}% |",
                f"| Average RSS | {related['average_rss_mib']:.2f} MiB |",
                f"| Maximum RSS | {related['maximum_rss_mib']:.2f} MiB |",
            ])
        lines.append(
            f"| Exited during measurement | {'yes' if related['exited_during_measurement'] else 'no'} |"
        )
        if metrics.get("combined_cpu_ms_per_minute") is not None:
            lines.append(
                f"| Combined app + related CPU | {metrics['combined_cpu_ms_per_minute']:.3f} ms/min |"
            )

    lines.extend(["", "## Policy checks", "", "| Check | Actual | Limit | Result |", "| --- | ---: | ---: | :---: |"])
    for check in result["checks"]:
        lines.append(
            f"| {check['name']} | {check['actual']:.3f} | {check['limit']:.3f} | "
            f"{'PASS' if check['passed'] else 'FAIL'} |"
        )

    if validity["warnings"]:
        lines.extend(["", "## Validity warnings", ""])
        lines.extend(f"- {warning}" for warning in validity["warnings"])
    return "\n".join(lines) + "\n"


def main() -> int:
    args = parse_arguments()
    policy_document = json.loads(args.policy.read_text(encoding="utf-8"))
    try:
        scenario_policy = policy_document["scenarios"][args.scenario]
    except KeyError as error:
        available = ", ".join(sorted(policy_document.get("scenarios", {})))
        raise SystemExit(f"Unknown scenario {args.scenario!r}; available: {available}") from error

    rows = load_samples(args.samples)
    first, last = rows[0], rows[-1]
    duration_seconds = (
        last["monotonic_time_ns"] - first["monotonic_time_ns"]
    ) / NANOSECONDS_PER_SECOND
    if duration_seconds <= 0:
        raise ValueError("Measured duration must be positive.")

    buckets = build_minute_buckets(rows)
    write_bucket_csv(args.output / "minute-buckets.csv", buckets)

    cpu_ms = (
        delta(first, last, "user_time_ns") + delta(first, last, "system_time_ns")
    ) / 1_000_000
    package_wakeups = delta(first, last, "package_idle_wakeups")
    interrupt_wakeups = delta(first, last, "interrupt_wakeups")
    disk_read_bytes = delta(first, last, "disk_read_bytes")
    disk_write_bytes = delta(first, last, "disk_write_bytes")
    energy_nj = delta(first, last, "energy_nj")
    energy_available = first["rusage_flavor"] >= 6 and any(row["energy_nj"] > 0 for row in rows)

    physical_footprints = [row["physical_footprint_bytes"] / BYTES_PER_MIB for row in rows]
    resident_sets = [row["resident_bytes"] / BYTES_PER_MIB for row in rows]
    cpu_bucket_rates = [float(bucket["cpu_ms_per_minute"]) for bucket in buckets]
    wakeup_bucket_rates = [
        float(bucket["package_idle_wakeups_per_minute"]) for bucket in buckets
    ]
    metrics: dict[str, Any] = {
        "duration_seconds": duration_seconds,
        "sample_count": len(rows),
        "cpu_ms": cpu_ms,
        "cpu_ms_per_minute": cpu_ms * 60.0 / duration_seconds,
        "average_cpu_percent": (cpu_ms / 1000.0) * 100.0 / duration_seconds,
        "p95_cpu_ms_per_minute": percentile(cpu_bucket_rates, 95),
        "package_idle_wakeups": package_wakeups,
        "package_idle_wakeups_per_minute": package_wakeups * 60.0 / duration_seconds,
        "p95_package_idle_wakeups_per_minute": percentile(wakeup_bucket_rates, 95),
        "interrupt_wakeups": interrupt_wakeups,
        "interrupt_wakeups_per_minute": interrupt_wakeups * 60.0 / duration_seconds,
        "disk_read_bytes": disk_read_bytes,
        "disk_write_bytes": disk_write_bytes,
        "logical_writes": delta(first, last, "logical_writes"),
        "average_resident_set_mib": fmean(resident_sets),
        "maximum_resident_set_mib": max(resident_sets),
        "ending_resident_set_mib": resident_sets[-1],
        "average_physical_footprint_mib": fmean(physical_footprints),
        "maximum_physical_footprint_mib": max(physical_footprints),
        "ending_physical_footprint_mib": physical_footprints[-1],
        "qos_background_cpu_ms": delta(first, last, "qos_background_ns") / 1_000_000,
        "qos_utility_cpu_ms": delta(first, last, "qos_utility_ns") / 1_000_000,
        "energy_counter_available": energy_available,
        "energy_millijoules": energy_nj / 1_000_000 if energy_available else None,
        "average_power_mw": energy_nj / duration_seconds / 1_000_000 if energy_available else None,
    }

    related_process: dict[str, Any] | None = None
    if args.related_samples is not None:
        if args.related_pid is None or args.related_process_command is None:
            raise ValueError("Related process metadata is required with related samples.")
        related_metrics = load_related_metrics(args.related_samples, duration_seconds)
        related_process = {
            "pid": args.related_pid,
            "command": args.related_process_command,
            "metrics": related_metrics,
        }
        if related_metrics["cpu_ms_per_minute"] is not None:
            metrics["combined_cpu_ms_per_minute"] = (
                metrics["cpu_ms_per_minute"] + related_metrics["cpu_ms_per_minute"]
            )

    limits = scenario_policy["limits"]
    checks = [
        metric_check("CPU ms/min", metrics["cpu_ms_per_minute"], limits["cpu_ms_per_minute"]),
        metric_check(
            "p95 CPU ms/min",
            metrics["p95_cpu_ms_per_minute"],
            limits["p95_cpu_ms_per_minute"],
        ),
        metric_check(
            "package-idle wakeups/min",
            metrics["package_idle_wakeups_per_minute"],
            limits["package_idle_wakeups_per_minute"],
        ),
        metric_check(
            "p95 package-idle wakeups/min",
            metrics["p95_package_idle_wakeups_per_minute"],
            limits["p95_package_idle_wakeups_per_minute"],
        ),
        metric_check("disk read bytes", disk_read_bytes, limits["disk_read_bytes"]),
        metric_check("disk write bytes", disk_write_bytes, limits["disk_write_bytes"]),
        metric_check(
            "maximum physical footprint MiB",
            metrics["maximum_physical_footprint_mib"],
            limits["maximum_physical_footprint_mib"],
        ),
    ]

    before_assertions = assertion_hits(args.assertions_before, args.pid)
    after_assertions = assertion_hits(args.assertions_after, args.pid)
    if args.related_pid is not None:
        before_assertions += assertion_hits(args.assertions_before, args.related_pid)
        after_assertions += assertion_hits(args.assertions_after, args.related_pid)
    assertion_check = {
        "name": "process power assertions at endpoints",
        "actual": len(before_assertions) + len(after_assertions),
        "limit": 0,
        "operator": "<=",
        "passed": not before_assertions and not after_assertions,
    }
    checks.append(assertion_check)

    battery_text = args.battery_status_file.read_text(encoding="utf-8")
    on_battery = "Battery Power" in battery_text
    validity_warnings: list[str] = []
    if args.build_kind != "release":
        validity_warnings.append("The target was not identified as a Release build.")
    if duration_seconds + args.sample_interval_seconds < scenario_policy["minimum_duration_seconds"]:
        validity_warnings.append(
            f"The policy requires at least {scenario_policy['minimum_duration_seconds']} measured seconds."
        )
    if args.warmup_seconds < scenario_policy["minimum_warmup_seconds"]:
        validity_warnings.append(
            f"The policy requires at least {scenario_policy['minimum_warmup_seconds']} warm-up seconds."
        )
    if scenario_policy.get("requires_battery_power", False) and not on_battery:
        validity_warnings.append("The policy requires the Mac to be running on battery power.")

    all_checks_passed = all(check["passed"] for check in checks)
    summary = {
        "schema_version": 1,
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "scenario": args.scenario,
        "scenario_description": scenario_policy["description"],
        "process": {
            "pid": args.pid,
            "command": args.process_command,
            "build_kind": args.build_kind,
        },
        "host": {
            "macos_version": platform.mac_ver()[0],
            "architecture": platform.machine(),
            "on_battery_power": on_battery,
        },
        "configuration": {
            "requested_duration_seconds": args.requested_duration_seconds,
            "warmup_seconds": args.warmup_seconds,
            "sample_interval_seconds": args.sample_interval_seconds,
            "policy_schema_version": policy_document["schema_version"],
        },
        "metrics": metrics,
        "related_process": related_process,
        "power_assertions": {
            "before": before_assertions,
            "after": after_assertions,
        },
        "result": {
            "status": "pass" if all_checks_passed else "fail",
            "checks": checks,
        },
        "validity": {
            "classification": "official" if not validity_warnings else "informational",
            "warnings": validity_warnings,
        },
    }

    (args.output / "summary.json").write_text(
        json.dumps(summary, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    (args.output / "summary.md").write_text(render_markdown(summary), encoding="utf-8")
    return 0 if all_checks_passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
