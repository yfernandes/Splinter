#!/usr/bin/env sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
zig_dir=$(CDPATH= cd -- "$script_dir/.." && pwd)
workspace_dir=$(CDPATH= cd -- "$zig_dir/.." && pwd)
svelte_dir="$workspace_dir/svelte-shell"
config_home="${XDG_CONFIG_HOME:-/tmp/zig-shell-bartest}"
config_dir="$config_home/zig-shell"
config_file="$config_dir/config.yaml"
source_config="$zig_dir/examples/bartest.config.yaml"
optimize="${OPTIMIZE:-Debug}"

build_svelte=1
stage_config=1
while [ "$#" -gt 0 ]; do
	case "$1" in
		--no-svelte-build)
			build_svelte=0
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
Usage: scripts/run-bartest.sh [--no-svelte-build] [--keep-config] [--config path] [-- zig-build-run-args...]

Builds the side-by-side Svelte shell, stages examples/bartest.config.yaml under
a temporary XDG_CONFIG_HOME, then launches zig build run.

Environment:
  XDG_CONFIG_HOME  Override temp config root. Defaults to /tmp/zig-shell-bartest.
  OPTIMIZE         Zig optimize mode. Defaults to Debug. Try ReleaseSmall.

Examples:
  scripts/run-bartest.sh
  scripts/run-bartest.sh --no-svelte-build
  scripts/run-bartest.sh --keep-config
  scripts/run-bartest.sh --config ./my-bartest.yaml
  scripts/run-bartest.sh -- -Ddev=true
EOF
			exit 0
			;;
		--)
			shift
			break
			;;
		*)
			break
			;;
	esac
done

if [ "$build_svelte" -eq 1 ]; then
	printf '==> Building Svelte shell at %s\n' "$svelte_dir"
	(cd "$svelte_dir" && bun run build)
else
	printf '==> Skipping Svelte build\n'
fi

if [ "$stage_config" -eq 1 ]; then
	printf '==> Staging bartest config at %s\n' "$config_file"
	mkdir -p "$config_dir"
	cp "$source_config" "$config_file"
else
	printf '==> Keeping existing config at %s\n' "$config_file"
fi

printf '==> Launching zig-shell bartest\n'
printf '    XDG_CONFIG_HOME=%s\n' "$config_home"
cd "$zig_dir"
XDG_CONFIG_HOME="$config_home" zig build -Doptimize="$optimize" run "$@"
