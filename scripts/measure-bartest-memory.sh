#!/usr/bin/env sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
zig_dir=$(CDPATH= cd -- "$script_dir/.." && pwd)
workspace_dir=$(CDPATH= cd -- "$zig_dir/.." && pwd)
svelte_dir="$workspace_dir/svelte-shell"
config_home="${XDG_CONFIG_HOME:-/tmp/zig-shell-bartest}"
config_dir="$config_home/zig-shell"
config_file="$config_dir/config.yaml"
log_file="${LOG_FILE:-$config_home/zig-shell.log}"
source_config="$zig_dir/examples/bartest.config.yaml"
interval="${INTERVAL:-1}"
optimize="${OPTIMIZE:-Debug}"
detail_every="${DETAIL_EVERY:-30}"
warmup_seconds="${WARMUP_SECONDS:-15}"

build_svelte=1
show_logs=0
stage_config=1
while [ "$#" -gt 0 ]; do
	case "$1" in
		--no-svelte-build)
			build_svelte=0
			shift
			;;
		--show-logs)
			show_logs=1
			shift
			;;
		--keep-config)
			stage_config=0
			shift
			;;
		--config)
			source_config="$2"
			shift 2
			;;
		--help|-h)
			cat <<EOF
Usage: scripts/measure-bartest-memory.sh [--no-svelte-build] [--show-logs] [--keep-config] [--config path]

Builds and launches the bartest shell directly from zig-out/bin/zig-shell, then
prints total RSS/PSS for the zig-shell process tree once per second.

Environment:
  XDG_CONFIG_HOME  Override temp config root. Defaults to /tmp/zig-shell-bartest.
  INTERVAL         Sampling interval in seconds. Defaults to 1.
  LOG_FILE         zig-shell log path. Defaults to \$XDG_CONFIG_HOME/zig-shell.log.
  OPTIMIZE         Zig optimize mode. Defaults to Debug. Try ReleaseSmall.
  DETAIL_EVERY     Print per-process PSS deltas every N samples. Defaults to 30.
  WARMUP_SECONDS   Delay delta/slope baseline until WebKit children spawn. Defaults to 15.
EOF
			exit 0
			;;
		*)
			printf 'unknown argument: %s\n' "$1" >&2
			exit 2
			;;
	esac
done

if [ "$build_svelte" -eq 1 ]; then
	printf '==> Building Svelte shell at %s\n' "$svelte_dir"
	(cd "$svelte_dir" && bun run build)
else
	printf '==> Skipping Svelte build\n'
fi

printf '==> Building zig-shell (%s)\n' "$optimize"
(cd "$zig_dir" && zig build -Doptimize="$optimize")

if [ "$stage_config" -eq 1 ]; then
	printf '==> Staging bartest config at %s\n' "$config_file"
	mkdir -p "$config_dir"
	cp "$source_config" "$config_file"
else
	printf '==> Keeping existing config at %s\n' "$config_file"
fi

children_of() {
	parent="$1"
	ps -eo pid=,ppid= | awk -v p="$parent" '$2 == p { print $1 }'
}

tree_pids() {
	root="$1"
	printf '%s\n' "$root"
	queue="$root"
	while [ -n "$queue" ]; do
		next=""
		for pid in $queue; do
			for child in $(children_of "$pid"); do
				printf '%s\n' "$child"
				next="$next $child"
			done
		done
		queue="$next"
	done
}

status_kib_for() {
	field="$1"
	pids="$2"
	total=0
	for pid in $pids; do
		if [ -r "/proc/$pid/status" ]; then
			kib=$(awk -v field="$field" '$1 == field ":" { print $2; found = 1; exit } END { if (!found) print 0 }' "/proc/$pid/status")
			total=$((total + kib))
		fi
	done
	printf '%s\n' "$total"
}

pss_kib_for() {
	pids="$1"
	total=0
	for pid in $pids; do
		if [ -r "/proc/$pid/smaps_rollup" ]; then
			kib=$(awk '$1 == "Pss:" { print $2; found = 1; exit } END { if (!found) print 0 }' "/proc/$pid/smaps_rollup")
			total=$((total + kib))
		fi
	done
	printf '%s\n' "$total"
}

pss_kib_for_pid() {
	pid="$1"
	if [ -r "/proc/$pid/smaps_rollup" ]; then
		awk '$1 == "Pss:" { print $2; found = 1; exit } END { if (!found) print 0 }' "/proc/$pid/smaps_rollup"
	else
		printf '0\n'
	fi
}

comm_for_pid() {
	pid="$1"
	if [ -r "/proc/$pid/comm" ]; then
		cat "/proc/$pid/comm"
	else
		printf '?'
	fi
}

process_names_for() {
	pids="$1"
	for pid in $pids; do
		if [ -r "/proc/$pid/comm" ]; then
			name=$(cat "/proc/$pid/comm")
			printf '%s:%s ' "$pid" "$name"
		else
			printf '%s:? ' "$pid"
		fi
	done
	printf '\n'
}

count_named() {
	pids="$1"
	pattern="$2"
	count=0
	for pid in $pids; do
		if [ -r "/proc/$pid/comm" ]; then
			name=$(cat "/proc/$pid/comm")
			case "$name" in
				*$pattern*) count=$((count + 1)) ;;
			esac
		fi
	done
	printf '%s\n' "$count"
}

print_process_breakdown() {
	pids="$1"
	printf '    processes: %s\n' "$(process_names_for "$pids")"
}

print_process_pss_details() {
	pids="$1"
	baseline_file="$2"
	tmp_file="$3"

	: > "$tmp_file"
	for pid in $pids; do
		name=$(comm_for_pid "$pid")
		pss=$(pss_kib_for_pid "$pid")
		base=$(awk -v pid="$pid" '$1 == pid { print $2; found = 1; exit } END { if (!found) print -1 }' "$baseline_file")
		if [ "$base" -lt 0 ]; then
			base="$pss"
			printf '%s %s\n' "$pid" "$pss" >> "$baseline_file"
		fi
		delta=$((pss - base))
		pss_mib=$(awk -v kib="$pss" 'BEGIN { printf "%.1f", kib / 1024 }')
		delta_mib=$(awk -v kib="$delta" 'BEGIN { printf "%+.1f", kib / 1024 }')
		printf '%s\t%s\t%s\t%s\n' "$pss" "$pid" "$name" "$delta_mib" >> "$tmp_file"
	done

	printf '    top pss processes:'
	sort -nr "$tmp_file" | sed -n '1,8p' | while IFS='	' read -r _pss pid name delta_mib; do
		pss=$(pss_kib_for_pid "$pid")
		pss_mib=$(awk -v kib="$pss" 'BEGIN { printf "%.1f", kib / 1024 }')
		printf ' %s:%s=%sMiB(%s)' "$pid" "$name" "$pss_mib" "$delta_mib"
	done
	printf '\n'
}

printf '==> Launching zig-shell bartest\n'
cd "$zig_dir"
if [ "$show_logs" -eq 1 ]; then
	XDG_CONFIG_HOME="$config_home" "$zig_dir/zig-out/bin/zig-shell" &
else
	: > "$log_file"
	XDG_CONFIG_HOME="$config_home" "$zig_dir/zig-out/bin/zig-shell" >"$log_file" 2>&1 &
fi
root_pid=$!
baseline_file=$(mktemp "${TMPDIR:-/tmp}/zig-shell-pss-baseline.XXXXXX")
detail_file=$(mktemp "${TMPDIR:-/tmp}/zig-shell-pss-detail.XXXXXX")

cleanup() {
	kill "$root_pid" 2>/dev/null || true
	wait "$root_pid" 2>/dev/null || true
	rm -f "$baseline_file" "$detail_file"
}
trap cleanup INT TERM EXIT

printf 'pid=%s\n' "$root_pid"
if [ "$show_logs" -eq 0 ]; then
	printf 'logs=%s\n' "$log_file"
fi
printf '\n'
printf '%-8s %8s %8s %8s %9s %5s %6s %6s %6s\n' "time" "rss" "pss" "delta" "mib/min" "procs" "web" "bwrap" "dbus"
printf '%-8s %8s %8s %8s %9s %5s %6s %6s %6s\n' "--------" "--------" "--------" "--------" "---------" "-----" "------" "------" "------"
last_processes=""
first_pss_kib=""
start_epoch=$(date '+%s')
baseline_epoch=""
sample=0
while kill -0 "$root_pid" 2>/dev/null; do
	sample=$((sample + 1))
	pids=$(tree_pids "$root_pid" | tr '\n' ' ')
	rss_kib=$(status_kib_for VmRSS "$pids")
	pss_kib=$(pss_kib_for "$pids")
	now_epoch=$(date '+%s')
	warmup_elapsed=$((now_epoch - start_epoch))
	if [ -z "$first_pss_kib" ] && [ "$warmup_elapsed" -ge "$warmup_seconds" ]; then
		first_pss_kib="$pss_kib"
		baseline_epoch="$now_epoch"
		: > "$baseline_file"
		printf '    baseline set after %ss warmup at %.1f MiB PSS\n' "$warmup_seconds" "$(awk -v kib="$first_pss_kib" 'BEGIN { printf "%.1f", kib / 1024 }')"
	fi
	rss_mib=$(awk -v kib="$rss_kib" 'BEGIN { printf "%.1f", kib / 1024 }')
	pss_mib=$(awk -v kib="$pss_kib" 'BEGIN { printf "%.1f", kib / 1024 }')
	if [ -n "$first_pss_kib" ]; then
		elapsed=$((now_epoch - baseline_epoch))
		if [ "$elapsed" -lt 1 ]; then
			elapsed=1
		fi
		delta_kib=$((pss_kib - first_pss_kib))
		delta_mib=$(awk -v kib="$delta_kib" 'BEGIN { printf "%+.1f", kib / 1024 }')
		rate_mib_min=$(awk -v kib="$delta_kib" -v sec="$elapsed" 'BEGIN { printf "%+.2f", (kib / 1024) * 60 / sec }')
	else
		delta_mib="warmup"
		rate_mib_min="warmup"
	fi
	count=$(set -- $pids; printf '%s' "$#")
	web_count=$(count_named "$pids" "WebKitWebProces")
	bwrap_count=$(count_named "$pids" "bwrap")
	dbus_count=$(count_named "$pids" "xdg-dbus-proxy")
	processes=$(process_names_for "$pids")
	printf '%-8s %8s %8s %8s %9s %5s %6s %6s %6s\n' "$(date '+%H:%M:%S')" "$rss_mib" "$pss_mib" "$delta_mib" "$rate_mib_min" "$count" "$web_count" "$bwrap_count" "$dbus_count"
	if [ "$processes" != "$last_processes" ]; then
		print_process_breakdown "$pids"
		last_processes="$processes"
	fi
	if [ "$detail_every" -gt 0 ] && [ $((sample % detail_every)) -eq 0 ]; then
		print_process_pss_details "$pids" "$baseline_file" "$detail_file"
	fi
	sleep "$interval"
done
