get_tmux_option() {
	local option="$1"
	local default_value="$2"
	local option_value=$(tmux show-option -gqv "$option")
	if [ -z "$option_value" ]; then
		echo "$default_value"
	else
		echo "$option_value"
	fi
}

set_tmux_option() {
	local option="$1"
	local value="$2"
	tmux set-option -gq "$option" "$value"
}

# multiple tmux server detection helpers

current_tmux_server_pid() {
	local server_pid="$(echo "$TMUX" | cut -f2 -d",")"
	if [ -z "$server_pid" ]; then
		server_pid="$(tmux display-message -p '#{pid}' 2>/dev/null)"
	fi
	echo "$server_pid"
}

current_tmux_socket_path() {
	local socket_path="$(echo "$TMUX" | cut -f1 -d",")"
	if [ -z "$socket_path" ]; then
		socket_path="$(tmux display-message -p '#{socket_path}' 2>/dev/null)"
	fi
	echo "$socket_path"
}

default_tmux_socket_dir() {
	# tmux puts server sockets in $TMUX_TMPDIR/tmux-<uid>, falling back to
	# $TMPDIR and then /tmp (tmux's make_label()).
	local base="${TMUX_TMPDIR:-${TMPDIR:-/tmp}}"
	echo "${base%/}/tmux-$(id -u)"
}

another_tmux_server_running_on_startup() {
	# Detect other *live* tmux servers by probing server sockets instead of
	# counting `ps | grep ^tmux` lines: transient client commands (e.g. `tmux
	# display-message` fired by other plugins or shell hooks at startup) were
	# miscounted as extra servers, silently disabling auto-save/auto-restore.
	# A socket probe only succeeds for a live server, so stale socket files
	# left behind by dead servers are ignored. Works on Linux and macOS.
	local current_socket="$(current_tmux_socket_path)"
	local current_dir
	if [ -n "$current_socket" ]; then
		current_dir="$(dirname "$current_socket")"
	else
		current_dir="$(default_tmux_socket_dir)"
		current_socket="$current_dir/default"
	fi
	local current_dir_physical="$(cd "$current_dir" 2>/dev/null && pwd -P)"
	[ -n "$current_dir_physical" ] || current_dir_physical="$current_dir"
	local current_socket_physical="$current_dir_physical/$(basename "$current_socket")"
	# Scan the current server's socket dir plus the default socket dir: they
	# can differ when TMUX_TMPDIR/TMPDIR or `tmux -S` is used.
	local seen_dirs=""
	local dir dir_physical socket socket_physical
	for dir in "$current_dir" "$(default_tmux_socket_dir)"; do
		dir_physical="$(cd "$dir" 2>/dev/null && pwd -P)"
		[ -n "$dir_physical" ] || dir_physical="$dir"
		if printf '%s\n' "$seen_dirs" | grep -Fxq "$dir_physical"; then
			continue
		fi
		seen_dirs="$seen_dirs$dir_physical
"
		for socket in "$dir_physical"/*; do
			# only probe our own socket files; skip dirs/regular files
			[ -S "$socket" ] && [ -O "$socket" ] || continue
			socket_physical="$dir_physical/$(basename "$socket")"
			[ "$socket_physical" == "$current_socket_physical" ] && continue
			if tmux -S "$socket" show-options -gq >/dev/null 2>&1; then
				return 0
			fi
		done
	done
	return 1
}
