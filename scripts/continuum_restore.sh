#!/usr/bin/env bash

CURRENT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

source "$CURRENT_DIR/helpers.sh"
source "$CURRENT_DIR/variables.sh"

auto_restore_enabled() {
	local auto_restore_value="$(get_tmux_option "$auto_restore_option" "$auto_restore_default")"
	[ "$auto_restore_value" == "on" ] && [ ! -f "$auto_restore_halt_file" ]
}

fetch_and_run_tmux_resurrect_restore_script() {
	# Wait for tmux-resurrect to initialize instead of a hardcoded "sleep 1":
	# on a slow boot or with many plugins the restore script path may not be
	# set yet after 1s, which silently skipped auto-restore. Poll every 0.2s
	# (fractional sleep works on GNU and BSD/macOS), keep a minimum ~1s
	# stabilization wait for the other plugins, give up silently after ~5s.
	local resurrect_restore_script_path=""
	local attempt=0
	local min_attempts=5   # 5 * 0.2s = 1s minimum stabilization wait
	local max_attempts=25  # 25 * 0.2s = 5s total timeout
	while [ "$attempt" -lt "$max_attempts" ]; do
		resurrect_restore_script_path="$(get_tmux_option "$resurrect_restore_path_option" "")"
		if [ -n "$resurrect_restore_script_path" ] && [ "$attempt" -ge "$min_attempts" ]; then
			break
		fi
		sleep 0.2
		attempt=$((attempt + 1))
	done
	if [ -z "$resurrect_restore_script_path" ]; then
		resurrect_restore_script_path="$(get_tmux_option "$resurrect_restore_path_option" "")"
	fi
	if [ -n "$resurrect_restore_script_path" ]; then
		"$resurrect_restore_script_path"
	fi
}

main() {
	# Advanced edge case handling: auto restore only if this is the only tmux
	# server. If another tmux server exists, it is assumed auto-restore is not wanted.
	if auto_restore_enabled && ! another_tmux_server_running_on_startup; then
		fetch_and_run_tmux_resurrect_restore_script
	fi
}
main
