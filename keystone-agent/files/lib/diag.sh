#!/bin/sh

ka_check_diag() {
	ka_param tool || ka_fail bad_param "tool is required"
	case "$KA_PV" in
	ping|ping6|traceroute|nslookup) KA_TOOL=$KA_PV ;;
	*) ka_fail bad_param "tool must be ping, ping6, traceroute or nslookup" ;;
	esac
	ka_param host || ka_fail bad_param "host is required"
	ka_is_host "$KA_PV" || ka_fail bad_param "host is not valid"
	KA_HOST=$KA_PV
	KA_COUNT=4
	if ka_param count; then
		ka_is_int "$KA_PV" 1 10 || ka_fail bad_param "count must be 1 to 10"
		KA_COUNT=$KA_PV
	fi
}

ka_m_diag() {
	ka_lock="$KA_STATE/diag.lock"
	ka_now=$(date +%s)
	if ! mkdir "$ka_lock" 2>/dev/null; then
		ka_ts=""
		read -r ka_ts 2>/dev/null < "$ka_lock/ts"
		case "$ka_ts" in ''|*[!0-9]*) ka_ts=0 ;; esac
		if [ $((ka_now - ka_ts)) -lt 20 ]; then
			ka_fail busy "another diagnostic is running"
		fi
		rm -rf "$ka_lock"
		mkdir "$ka_lock" 2>/dev/null || ka_fail busy "another diagnostic is running"
	fi
	printf '%s' "$ka_now" > "$ka_lock/ts"
	trap 'rm -rf "$KA_STATE/diag.lock"' EXIT
	case "$KA_TOOL" in
	ping|ping6) set -- -c "$KA_COUNT" -W 2 ;;
	traceroute) set -- -w 2 -q 1 -m 20 ;;
	*) set -- ;;
	esac
	ka_timed 15 "$KA_TOOL" "$@" "$KA_HOST" > "$T/diag.out" 2>&1
	ka_code=$ka_rc
	printf '{"output":"'
	ka_esc 16384 < "$T/diag.out"
	printf '","code":%d}' "$ka_code"
}
