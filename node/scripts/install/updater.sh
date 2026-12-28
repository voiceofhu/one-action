#!/bin/sh

configure_host_updater() {
	UPDATER_FILE=${UPDATER_FILE:-${INSTALL_DIR}/updater.sh}
	UPDATER_SERVICE_FILE=${UPDATER_SERVICE_FILE:-/etc/systemd/system/one-node-updater.service}
	UPDATER_PATH_FILE=${UPDATER_PATH_FILE:-/etc/systemd/system/one-node-updater.path}
	if command -v systemctl >/dev/null 2>&1; then
		HOST_UPDATER_ENABLED="true"
	else
		HOST_UPDATER_ENABLED="false"
	fi
}

# Upgrades refresh the updater script and units of the target release.
enable_host_updater_for_upgrade() {
	configure_host_updater
	install_host_updater
}

record_host_updater_manifest_paths() {
	[ "${HOST_UPDATER_ENABLED:-false}" = "true" ] || return 0
	for host_updater_path in \
		"$MANIFEST_UPDATER_PATH" \
		"$MANIFEST_UPDATER_SERVICE_PATH" \
		"$MANIFEST_UPDATER_PATH_UNIT_PATH"
	do
		if ! manifest_has_owned_path "$host_updater_path"; then
			manifest_append_owned_path "$host_updater_path" ||
				die "unable to record host updater path"
			MANIFEST_OWNED_COUNT=$((MANIFEST_OWNED_COUNT + 1))
		fi
	done
}

install_host_updater() {
	[ "${HOST_UPDATER_ENABLED:-false}" = "true" ] || return 0
	updater_temp_dir=$(mktemp -d "/tmp/one-node-host-updater.XXXXXX")
	chmod 0700 "$updater_temp_dir"
	updater_script_source="${updater_temp_dir}/updater.sh"
	updater_service_source="${updater_temp_dir}/one-node-updater.service"
	updater_path_source="${updater_temp_dir}/one-node-updater.path"

	cat >"$updater_script_source" <<'EOF'
#!/bin/sh
set -eu
umask 077

update_dir=${ONE_NODE_UPDATE_DIR:-/var/lib/one-node/update}
request_file="${update_dir}/request"
running_file="${update_dir}/request.running"
status_file="${update_dir}/status"
installer=${ONE_NODE_INSTALLER:-/opt/one-node/install.sh}

fail() {
	printf '%s\n' "[one-node-updater] $*" >&2
	rm -f -- "$request_file"
	sync -f "$update_dir" 2>/dev/null || true
	exit 1
}

write_status() {
	state=$1
	message=$2
	temporary=$(mktemp "${update_dir}/.status.XXXXXX")
	chmod 0600 "$temporary"
	# The native node runs as one-node and must read the status back.
	chown -h --reference="$update_dir" "$temporary"
	printf '%s\n' \
		"command_id=${command_id}" \
		"version=${version}" \
		"state=${state}" \
		"requested_at=${requested_at}" \
		"updated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
		"message=${message}" >"$temporary"
	sync -f "$temporary"
	mv -f -- "$temporary" "$status_file"
	sync -f "$update_dir"
}

[ -f "$request_file" ] && [ ! -L "$request_file" ] || fail "request is missing or unsafe"
[ "$(stat -c %a "$request_file")" = 600 ] || fail "request permissions must be 0600"
case $(wc -l <"$request_file" | tr -d ' ') in 6) ;; *) fail "request has an invalid field count" ;; esac
command_id=$(sed -n 's/^command_id=//p' "$request_file")
version=$(sed -n 's/^version=//p' "$request_file")
state=$(sed -n 's/^state=//p' "$request_file")
requested_at=$(sed -n 's/^requested_at=//p' "$request_file")
updated_at=$(sed -n 's/^updated_at=//p' "$request_file")
message=$(sed -n 's/^message=//p' "$request_file")
case "$command_id" in ''|*[!A-Za-z0-9._:-]*) fail "command_id is invalid" ;; esac
[ "${#command_id}" -le 128 ] || fail "command_id is too long"
case "$version" in ''|*[!0-9.]*) fail "version is invalid" ;; esac
old_ifs=$IFS
IFS=.
set -- $version
IFS=$old_ifs
[ "$#" -eq 3 ] || fail "version must have exactly three numeric components"
for version_part in "$@"; do
	case "$version_part" in 0|[1-9]|[1-9][0-9]*) ;; *) fail "version is not canonical" ;; esac
done
[ "$state" = pending ] || fail "request state must be pending"
[ -n "$requested_at" ] && [ -n "$updated_at" ] && [ -z "$message" ] || fail "request metadata is invalid"
[ -x "$installer" ] && [ ! -L "$installer" ] || fail "persistent installer is missing or unsafe"

# Keep the last completed log readable until its replacement is ready.
rotate_upgrade_logs() {
	[ -f "$output_file" ] && [ ! -L "$output_file" ] || return 0
	for index in 9 8 7 6 5 4 3 2 1; do
		previous="$output_file.$index"
		archive="$output_file.$((index + 1))"
		[ -f "$previous" ] && [ ! -L "$previous" ] || continue
		[ ! -d "$archive" ] && [ ! -L "$archive" ] || return 1
		mv -f -- "$previous" "$archive" || return 1
	done
	[ ! -e "$output_file.1" ] && [ ! -L "$output_file.1" ] || return 1
	ln "$output_file" "$output_file.1" 2>/dev/null ||
		mv -f -- "$output_file" "$output_file.1"
}

finish_upgrade() {
	trap '' HUP INT TERM
	rotate_upgrade_logs || printf '%s\n' '[one-node-updater] unable to rotate upgrade history' >&2
	if [ ! -d "$output_file" ] && mv -f -- "$temporary_output" "$output_file"; then
		sync -f "$output_file" || printf '%s\n' '[one-node-updater] unable to sync upgrade log' >&2
	else
		printf '%s\n' "[one-node-updater] upgrade log retained at $temporary_output" >&2
	fi
	write_status "$1" "$2"
	rm -f -- "$running_file"
	sync -f "$update_dir"
}

output_file="${update_dir}/last-upgrade.log"
temporary_output=$(mktemp "${update_dir}/.upgrade-output.XXXXXX")
chmod 0600 "$temporary_output"
mv -f -- "$request_file" "$running_file"
write_status running "upgrade started"
trap 'finish_upgrade failed "upgrade was interrupted"; exit 1' HUP INT TERM
if {
	printf '[one-node-updater] command_id=%s version=%s requested_at=%s\n' "$command_id" "$version" "$requested_at"
	"$installer" --upgrade "$version"
} >"$temporary_output" 2>&1; then
	cat "$temporary_output"
	finish_upgrade succeeded "upgrade completed"
	exit 0
fi
cat "$temporary_output" >&2
failure_message=$(sed -n 's/^\[one-node\] error: //p' "$temporary_output" | tail -n 1)
if [ -z "$failure_message" ]; then
	failure_message=$(awk 'NR > 1 && NF { message = $0 } END { print message }' "$temporary_output")
fi
[ -n "$failure_message" ] || failure_message="upgrade failed"
failure_message=$(printf '%s' "$failure_message" | tr '\r\n' '  ' | cut -c 1-1000)
finish_upgrade failed "$failure_message"
exit 1
EOF

	cat >"$updater_service_source" <<EOF
[Unit]
Description=One Node host updater
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
# The node treats a record older than 30 minutes as abandoned; stop first.
TimeoutStartSec=20min
Environment="ONE_NODE_UPDATE_DIR=${ONE_NODE_STATE_DIR}/update"
Environment="ONE_NODE_INSTALLER=${INSTALL_DIR}/install.sh"
ExecStart=${INSTALL_DIR}/updater.sh
UMask=0077
EOF

	cat >"$updater_path_source" <<EOF
[Unit]
Description=Watch for One Node host update requests

[Path]
PathExists=${ONE_NODE_STATE_DIR}/update/request
Unit=one-node-updater.service

[Install]
WantedBy=multi-user.target
EOF

	install -d -m 0700 "${ONE_NODE_STATE_DIR}/update"
	chown -hR --reference="$ONE_NODE_STATE_DIR" "${ONE_NODE_STATE_DIR}/update"
	# An upgrade may be running the previous script while refreshing it.
	replace_managed_file "$updater_script_source" "$UPDATER_FILE" 0700 ||
		die "unable to install the host updater"
	install -m 0644 "$updater_service_source" "$UPDATER_SERVICE_FILE"
	install -m 0644 "$updater_path_source" "$UPDATER_PATH_FILE"
	rm -rf -- "$updater_temp_dir"
	systemctl daemon-reload
	systemctl enable --now one-node-updater.path
}
