#!/usr/bin/env bash

CURRENT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

source "$CURRENT_DIR/helpers.sh"
source "$CURRENT_DIR/variables.sh"
source "$CURRENT_DIR/shared.sh"

supported_tmux_version_ok() {
	"$CURRENT_DIR/check_tmux_version.sh" "$SUPPORTED_VERSION"
}

get_interval() {
	get_tmux_option "$auto_save_interval_option" "$auto_save_interval_default"
}

auto_save_not_disabled() {
	[ "$(get_interval)" -gt 0 ]
}

enough_time_since_last_run_passed() {
	local last_saved_timestamp="$(get_tmux_option "$last_auto_save_option" "0")"
	local interval_minutes="$(get_interval)"
	local interval_seconds="$((interval_minutes * 60))"
	local next_run="$((last_saved_timestamp + $interval_seconds))"
	[ "$(current_timestamp)" -ge "$next_run" ]
}

fetch_and_run_tmux_resurrect_save_script() {
	local resurrect_save_script_path="$(get_tmux_option "$resurrect_save_path_option" "")"
	if [ -z "$resurrect_save_script_path" ]; then
		# nothing to run: don't leak the lock acquired in main()
		release_lock
		return 0
	fi
	# Run the save synchronously inside a lock-protected background subshell.
	# The parent exits immediately so the tmux status-right interpolation
	# never blocks, while the lock stays held until the save really finishes.
	# The EXIT trap releases the lock even when the save script fails.
	(
		trap release_lock EXIT
		set_last_save_timestamp
		"$resurrect_save_script_path" "quiet" >/dev/null 2>&1
	) >/dev/null 2>&1 &
}

# Global (not local): the background subshell's EXIT trap needs it.
lock_dir=""
lock_stale_minutes=10

release_lock() {
	# rmdir only removes the directory if empty; we never put files in it.
	rmdir "$lock_dir" 2>/dev/null
}

acquire_lock() {
	# Sometimes tmux starts multiple saves in parallel. We want only one
	# save to be running, otherwise we can get corrupted saved state.
	# mkdir is atomic on both Linux and macOS: exactly one caller wins.
	lock_dir="/tmp/tmux-continuum-$(current_tmux_server_pid)-lock"
	local attempt=0
	while [ "$attempt" -lt 2 ]; do
		if mkdir "$lock_dir" 2>/dev/null; then
			return 0
		fi
		# Lock already held. If it is stale (holder died without cleanup,
		# e.g. SIGKILL or reboot), remove it and retry the atomic mkdir once.
		# `find -prune -mmin -print` is portable across GNU and BSD/macOS.
		# NOTE: stale stealing has a small residual race, see below.
		if [ -n "$(find "$lock_dir" -prune -mmin +"$lock_stale_minutes" -print 2>/dev/null)" ]; then
			# rmdir for our (empty) lock dirs; rm -f fallback in case a
			# stray regular file/symlink ever occupies the lock path.
			rmdir "$lock_dir" 2>/dev/null || rm -f "$lock_dir" 2>/dev/null
		else
			return 1
		fi
		attempt=$((attempt + 1))
	done
	return 1
}

main() {
	if supported_tmux_version_ok && auto_save_not_disabled && enough_time_since_last_run_passed && acquire_lock; then
		fetch_and_run_tmux_resurrect_save_script
	fi
}
main
