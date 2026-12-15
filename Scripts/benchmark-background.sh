#!/bin/zsh

set -euo pipefail
zmodload zsh/datetime

benchmark_script_dir="${0:A:h}"
benchmark_workspace="${benchmark_script_dir:h}"
benchmark_policy="${benchmark_script_dir}/background-benchmark-policy.json"
benchmark_snapshot_source="${benchmark_script_dir}/process-resource-snapshot.c"
benchmark_summarizer="${benchmark_script_dir}/summarize-background-benchmark.py"

benchmark_pid=""
benchmark_related_pid=""
benchmark_duration=900
benchmark_warmup=120
benchmark_interval=1
benchmark_scenario="system-hidden"
benchmark_output=""
benchmark_allow_non_release=false

usage() {
  print -u2 "Usage:"
  print -u2 "  benchmark-background.sh --pid <pid> [options]"
  print -u2 ""
  print -u2 "Options:"
  print -u2 "  --scenario <name>       system-hidden, custom-hidden, or after-ui-close"
  print -u2 "  --duration <seconds>    measured duration (default: 900)"
  print -u2 "  --warmup <seconds>      settling time before measurement (default: 120)"
  print -u2 "  --interval <seconds>    snapshot interval (default: 1)"
  print -u2 "  --output <directory>    artifact directory"
  print -u2 "  --related-pid <pid>     also sample a related process (for Eirlo, the fan helper)"
  print -u2 "  --allow-non-release     permit an informational Debug/non-Release run"
}

is_positive_integer() {
  [[ "$1" =~ '^[1-9][0-9]*$' ]]
}

is_nonnegative_integer() {
  [[ "$1" =~ '^[0-9]+$' ]]
}

while (( $# > 0 )); do
  case "$1" in
    --pid)
      (( $# >= 2 )) || { usage; exit 64; }
      benchmark_pid="$2"
      shift 2
      ;;
    --scenario)
      (( $# >= 2 )) || { usage; exit 64; }
      benchmark_scenario="$2"
      shift 2
      ;;
    --duration)
      (( $# >= 2 )) || { usage; exit 64; }
      benchmark_duration="$2"
      shift 2
      ;;
    --warmup)
      (( $# >= 2 )) || { usage; exit 64; }
      benchmark_warmup="$2"
      shift 2
      ;;
    --interval)
      (( $# >= 2 )) || { usage; exit 64; }
      benchmark_interval="$2"
      shift 2
      ;;
    --output)
      (( $# >= 2 )) || { usage; exit 64; }
      benchmark_output="$2"
      shift 2
      ;;
    --related-pid)
      (( $# >= 2 )) || { usage; exit 64; }
      benchmark_related_pid="$2"
      shift 2
      ;;
    --allow-non-release)
      benchmark_allow_non_release=true
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      print -u2 "Unknown option: $1"
      usage
      exit 64
      ;;
  esac
done

if ! is_positive_integer "$benchmark_pid"; then
  print -u2 "PID must be a positive integer."
  exit 64
fi
if [[ -n "$benchmark_related_pid" ]] && ! is_positive_integer "$benchmark_related_pid"; then
  print -u2 "Related PID must be a positive integer."
  exit 64
fi
if ! is_positive_integer "$benchmark_duration"; then
  print -u2 "Duration must be a positive integer."
  exit 64
fi
if ! is_nonnegative_integer "$benchmark_warmup"; then
  print -u2 "Warm-up must be a nonnegative integer."
  exit 64
fi
if ! is_positive_integer "$benchmark_interval"; then
  print -u2 "Interval must be a positive integer."
  exit 64
fi
if (( benchmark_interval > benchmark_duration )); then
  print -u2 "Interval must not exceed the measured duration."
  exit 64
fi
if ! /usr/bin/python3 -c 'import json, sys; sys.exit(0 if sys.argv[2] in json.load(open(sys.argv[1]))["scenarios"] else 1)' \
  "$benchmark_policy" "$benchmark_scenario"; then
  print -u2 "Unknown benchmark scenario: ${benchmark_scenario}"
  exit 64
fi
if ! kill -0 "$benchmark_pid" 2>/dev/null; then
  print -u2 "Process ${benchmark_pid} is not running."
  exit 69
fi

benchmark_process_command="$(ps -p "$benchmark_pid" -o command= | sed -e 's/^[[:space:]]*//')"
if [[ -z "$benchmark_process_command" ]]; then
  print -u2 "Could not resolve process ${benchmark_pid}."
  exit 69
fi

benchmark_related_process_command=""
if [[ -n "$benchmark_related_pid" ]]; then
  benchmark_related_process_command="$(ps -p "$benchmark_related_pid" -o command= | sed -e 's/^[[:space:]]*//')"
  if [[ -z "$benchmark_related_process_command" ]]; then
    print -u2 "Could not resolve related process ${benchmark_related_pid}."
    exit 69
  fi
fi

benchmark_build_kind="unknown"
if [[ "$benchmark_process_command" == *"/Release/"* ]]; then
  benchmark_build_kind="release"
elif [[ "$benchmark_process_command" == *"/Debug/"* ]]; then
  benchmark_build_kind="non-release"
fi
if [[ "$benchmark_build_kind" != "release" && "$benchmark_allow_non_release" != true ]]; then
  print -u2 "Official benchmarks require a Release build."
  print -u2 "Resolved command: ${benchmark_process_command}"
  print -u2 "Pass --allow-non-release only for a short informational harness check."
  exit 65
fi

if [[ -z "$benchmark_output" ]]; then
  benchmark_output="${benchmark_workspace}/.performance-results/$(date +%Y%m%d-%H%M%S)-${benchmark_scenario}"
fi
benchmark_output="${benchmark_output:A}"
if [[ -e "$benchmark_output" ]]; then
  print -u2 "Output path already exists: ${benchmark_output}"
  exit 73
fi
mkdir -p "$benchmark_output"

benchmark_temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/eirlo-background-benchmark.XXXXXX")"
benchmark_snapshot_binary="${benchmark_temp_dir}/process-resource-snapshot"
cleanup() {
  rm -f -- "$benchmark_snapshot_binary"
  rmdir -- "$benchmark_temp_dir" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

/usr/bin/clang -std=c17 -O2 -Wall -Wextra -Werror \
  "$benchmark_snapshot_source" -o "$benchmark_snapshot_binary"

{
  print "schema_version=1"
  print "scenario=${benchmark_scenario}"
  print "pid=${benchmark_pid}"
  print "process_command=${benchmark_process_command}"
  print "build_kind=${benchmark_build_kind}"
  print "related_pid=${benchmark_related_pid}"
  print "related_process_command=${benchmark_related_process_command}"
  print "requested_duration_seconds=${benchmark_duration}"
  print "warmup_seconds=${benchmark_warmup}"
  print "sample_interval_seconds=${benchmark_interval}"
  print "started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  print "hardware_model=$(sysctl -n hw.model 2>/dev/null || print unknown)"
  print "architecture=$(uname -m)"
  print "macos_version=$(sw_vers -productVersion)"
  print "macos_build=$(sw_vers -buildVersion)"
} > "${benchmark_output}/metadata.txt"

if (( benchmark_warmup > 0 )); then
  print "Settling for ${benchmark_warmup} seconds before measurement..."
  sleep "$benchmark_warmup"
  if ! kill -0 "$benchmark_pid" 2>/dev/null; then
    print -u2 "Process ${benchmark_pid} exited during warm-up."
    exit 69
  fi
fi

/usr/bin/pmset -g batt > "${benchmark_output}/battery-status.txt" 2>&1 || true
/usr/bin/pmset -g assertions > "${benchmark_output}/power-assertions-before.txt" 2>&1 || true
/usr/bin/nettop -P -x -n -L 1 -p "$benchmark_pid" \
  > "${benchmark_output}/network-before.csv" 2>&1 || true

benchmark_samples_file="${benchmark_output}/samples.csv"
"$benchmark_snapshot_binary" --header > "$benchmark_samples_file"
"$benchmark_snapshot_binary" "$benchmark_pid" >> "$benchmark_samples_file"

benchmark_related_samples_file=""
sample_related_process() {
  local related_line
  local -a related_fields
  related_line="$(ps -p "$benchmark_related_pid" -o pid= -o time= -o %cpu= -o rss= -o state= 2>/dev/null || true)"
  if [[ -z "$related_line" ]]; then
    print -r -- "${EPOCHREALTIME},${benchmark_related_pid},,,,,exited" >> "$benchmark_related_samples_file"
    return
  fi
  related_fields=(${=related_line})
  print -r -- "${EPOCHREALTIME},${related_fields[1]},${related_fields[2]},${related_fields[3]},${related_fields[4]},${related_fields[5]},running" \
    >> "$benchmark_related_samples_file"
}

if [[ -n "$benchmark_related_pid" ]]; then
  benchmark_related_samples_file="${benchmark_output}/related-process-samples.csv"
  print "timestamp_epoch,pid,cpu_time,cpu_percent,rss_kib,state,status" \
    > "$benchmark_related_samples_file"
  sample_related_process
fi

benchmark_sample_count=$(( (benchmark_duration + benchmark_interval - 1) / benchmark_interval ))
print "Measuring ${benchmark_scenario} for approximately ${benchmark_duration} seconds..."
for benchmark_sample_index in $(seq 1 "$benchmark_sample_count"); do
  sleep "$benchmark_interval"
  if ! kill -0 "$benchmark_pid" 2>/dev/null; then
    print -u2 "Process ${benchmark_pid} exited during measurement."
    exit 69
  fi
  "$benchmark_snapshot_binary" "$benchmark_pid" >> "$benchmark_samples_file"
  if [[ -n "$benchmark_related_pid" ]]; then
    sample_related_process
  fi
done

/usr/bin/pmset -g assertions > "${benchmark_output}/power-assertions-after.txt" 2>&1 || true
/usr/bin/nettop -P -x -n -L 1 -p "$benchmark_pid" \
  > "${benchmark_output}/network-after.csv" 2>&1 || true
/usr/bin/footprint "$benchmark_pid" > "${benchmark_output}/footprint.txt" 2>&1 || true
/usr/bin/vmmap -summary "$benchmark_pid" > "${benchmark_output}/vmmap.txt" 2>&1 || true
/usr/bin/memory_pressure > "${benchmark_output}/memory-pressure.txt" 2>&1 || true
/usr/bin/top -l 2 -s 1 -pid "$benchmark_pid" \
  -stats pid,command,cpu,time,mem,threads,idlew,power \
  > "${benchmark_output}/top.txt" 2>&1 || true
if [[ -n "$benchmark_related_pid" ]]; then
  /usr/bin/top -l 2 -s 1 -pid "$benchmark_related_pid" \
    -stats pid,command,cpu,time,mem,threads,idlew,power \
    > "${benchmark_output}/related-process-top.txt" 2>&1 || true
fi
/usr/bin/sample "$benchmark_pid" 5 -file "${benchmark_output}/sample.txt" >/dev/null 2>&1 || true

benchmark_summary_status=0
benchmark_summary_arguments=(
  --samples "$benchmark_samples_file"
  --policy "$benchmark_policy"
  --scenario "$benchmark_scenario"
  --output "$benchmark_output"
  --pid "$benchmark_pid"
  --warmup-seconds "$benchmark_warmup"
  --requested-duration-seconds "$benchmark_duration"
  --sample-interval-seconds "$benchmark_interval"
  --process-command "$benchmark_process_command"
  --build-kind "$benchmark_build_kind"
  --battery-status-file "${benchmark_output}/battery-status.txt"
  --assertions-before "${benchmark_output}/power-assertions-before.txt"
  --assertions-after "${benchmark_output}/power-assertions-after.txt"
)
if [[ -n "$benchmark_related_pid" ]]; then
  benchmark_summary_arguments+=(
    --related-samples "$benchmark_related_samples_file"
    --related-pid "$benchmark_related_pid"
    --related-process-command "$benchmark_related_process_command"
  )
fi
/usr/bin/python3 "$benchmark_summarizer" "${benchmark_summary_arguments[@]}" \
  || benchmark_summary_status=$?

print ""
sed -n '1,220p' "${benchmark_output}/summary.md"
print "Artifacts: ${benchmark_output}"
exit "$benchmark_summary_status"
