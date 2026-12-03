#!/bin/sh

UBUS=${UBUS:-ubus}
UCI=${UCI:-uci}
KA_ROOT=${KA_ROOT:-}
KA_STATE=${KA_STATE:-/tmp/keystone-agent}

KA_PRE='
function jws(   c) { while ((c = substr(JS, JI, 1)) == " " || c == "\t" || c == "\n" || c == "\r") JI++ }
function hex(h,   i, n, c) { n = 0; h = tolower(h); for (i = 1; i <= length(h); i++) { c = index("0123456789abcdef", substr(h, i, 1)); if (!c) return -1; n = n * 16 + c - 1 } return n }
function ub(n) { return sprintf("%c", n) }
function utf8(cp) {
	if (cp < 1) return ""
	if (cp < 128) return ub(cp)
	if (cp < 2048) return ub(192 + int(cp / 64)) ub(128 + cp % 64)
	if (cp < 65536) return ub(224 + int(cp / 4096)) ub(128 + int(cp / 64) % 64) ub(128 + cp % 64)
	return ub(240 + int(cp / 262144)) ub(128 + int(cp / 4096) % 64) ub(128 + int(cp / 64) % 64) ub(128 + cp % 64)
}
function junesc(s,   o, i, n, c, d, cp, lo) {
	o = ""; n = length(s)
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (c != "\\") { o = o c; continue }
		d = substr(s, ++i, 1)
		if (d == "n") o = o "\n"; else if (d == "t") o = o "\t"; else if (d == "r") o = o "\r"
		else if (d == "b" || d == "f") continue
		else if (d == "u") {
			cp = hex(substr(s, i + 1, 4)); i += 4
			if (cp >= 55296 && cp < 56320 && substr(s, i + 1, 2) == "\\u") { lo = hex(substr(s, i + 3, 4)); if (lo >= 56320 && lo < 57344) { cp = 65536 + (cp - 55296) * 1024 + (lo - 56320); i += 6 } }
			if (cp >= 55296 && cp < 57344) cp = 65533
			o = o utf8(cp)
		} else o = o d
	}
	return o
}
function jrs(   st, ch) {
	JI++; st = JI
	while (1) { ch = substr(JS, JI, 1); if (ch == "\\") { JI += 2; continue } if (ch == "\"" || ch == "") break; JI++ }
	ch = substr(JS, st, JI - st); JI++
	if (index(ch, "\\")) ch = junesc(ch)
	return ch
}
function jval(path,   ch, k, n, ks, st) {
	jws(); ch = substr(JS, JI, 1)
	if (ch == "{") {
		JI++; ks = ""; n = 0; jws()
		if (substr(JS, JI, 1) == "}") { JI++; V[path "/@"] = ""; return }
		while (1) {
			jws(); k = jrs(); jws(); JI++
			jval(path "/" k); ks = ks (n++ ? "\001" : "") k
			jws(); ch = substr(JS, JI, 1); JI++
			if (ch != ",") break
		}
		V[path "/@"] = ks; return
	}
	if (ch == "[") {
		JI++; n = 0; jws()
		if (substr(JS, JI, 1) == "]") { JI++; V[path "/#"] = 0; return }
		while (1) {
			jval(path "/" n); n++
			jws(); ch = substr(JS, JI, 1); JI++
			if (ch != ",") break
		}
		V[path "/#"] = n; return
	}
	if (ch == "\"") { V[path] = jrs(); return }
	st = JI
	while ((ch = substr(JS, JI, 1)) != "" && index(",}] \t\r\n", ch) == 0) JI++
	V[path] = substr(JS, st, JI - st)
}
function loadj(f, p,   l) {
	JS = ""
	while ((getline l < f) > 0) JS = JS l "\n"
	close(f)
	if (JS != "") { JI = 1; jval(p) }
}
function lease_load(   a, n, i, l) { n = split(ENVIRON["A_leases"], a, "\n"); NLL = 0; for (i = 1; i <= n; i++) { while ((getline l < a[i]) > 0) LL[++NLL] = l; close(a[i]) } }
function clean(s,   cc) { cc = "[\001-\010\013-\037\177]"; if (s ~ cc) gsub(cc, "", s); return s }
function u8fix(s,   o, i, n, c, b, k, j, ok, b2) {
	if (!OB[65]) { for (i = 1; i < 256; i++) OB[sprintf("%c", i)] = i; OB[65] = 1 }
	o = ""; n = length(s); i = 1
	while (i <= n) {
		c = substr(s, i, 1); b = OB[c]
		if (b < 128 && b > 0) { o = o c; i++; continue }
		k = b >= 194 && b <= 223 ? 1 : b >= 224 && b <= 239 ? 2 : b >= 240 && b <= 244 ? 3 : 0
		ok = k > 0 && i + k <= n
		for (j = 1; ok && j <= k; j++) { b2 = OB[substr(s, i + j, 1)]; if (b2 < 128 || b2 > 191) ok = 0; else if (j == 1 && ((b == 224 && b2 < 160) || (b == 237 && b2 > 159) || (b == 240 && b2 < 144) || (b == 244 && b2 > 143))) ok = 0 }
		if (ok) { o = o substr(s, i, k + 1); i += k + 1 } else { o = o "\357\277\275"; i++ }
	}
	return o
}
function esc(s,   o, i, n, c) {
	s = clean(s)
	if (s ~ /[\200-\377]/) s = u8fix(s)
	if (s !~ /[\\"\t\r\n]/) return s
	o = ""; n = length(s)
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (c == "\\") o = o "\\\\"
		else if (c == "\"") o = o "\\\""
		else if (c == "\t") o = o "\\t"
		else if (c == "\r") o = o "\\r"
		else if (c == "\n") o = o "\\n"
		else o = o c
	}
	return o
}
function str(s) { return "\"" esc(s) "\"" }
function jstr(s) { return "\"" s "\"" }
function isnum(s) { return s ~ /^-?(0|[1-9][0-9]*)(\.[0-9]+)?$/ }
function add(o, k, v) { return o (o == "" ? "" : ",") "\"" k "\":" v }
function adds(o, k, v) { v = clean(v); return v == "" ? o : add(o, k, str(v)) }
function addj(o, k, v) { return v == "" ? o : add(o, k, jstr(v)) }
function addn(o, k, v) { return isnum(v) ? add(o, k, v) : o }
function addb(o, k, v) { return add(o, k, v ? "true" : "false") }
function cnt(p) { return V[p "/#"] + 0 }
function keys(p, a,   n) { if (V[p "/@"] == "") return 0; return split(V[p "/@"], a, "\001") }
function mac(s) { s = tolower(s); return s ~ /^[0-9a-f][0-9a-f](:[0-9a-f][0-9a-f]){5}$/ ? s : "" }
function jlist(s, sep,   a, n, i, o) { n = split(s, a, sep); o = ""; for (i = 1; i <= n; i++) if (a[i] != "") o = o (o == "" ? "" : ",") str(a[i]); return "[" o "]" }
function sysboard(   r, b) {
	r = adds("", "version", V["sysboard/release/version"]); r = adds(r, "revision", V["sysboard/release/revision"]); r = adds(r, "target", V["sysboard/release/target"]); r = adds(r, "distribution", V["sysboard/release/distribution"])
	b = adds("", "model", V["sysboard/model"]); b = adds(b, "name", V["sysboard/board_name"]); b = adds(b, "hostname", V["sysboard/hostname"]); b = adds(b, "kernel", V["sysboard/kernel"])
	BO = b; RE = r
}
function memcalc() {
	MT = V["sysinfo/memory/total"] + 0; MA = V["sysinfo/memory/available"] + 0
	if (MA == 0) MA = V["sysinfo/memory/free"] + V["sysinfo/memory/buffered"] + V["sysinfo/memory/cached"]
}
function topn(K, cn, lim, OUT,   k, i, best, used, m) {
	m = cn < lim ? cn : lim
	for (k = 1; k <= m; k++) {
		best = 0
		for (i = 1; i <= cn; i++) if (!(i in used) && (best == 0 || K[i] > K[best])) best = i
		used[best] = 1; OUT[k] = best
	}
	return m
}
function cutline(s, n) {
	if (length(s) <= n) return s
	s = substr(s, 1, n)
	if (match(s, /\n[^\n]*$/)) s = substr(s, 1, RSTART - 1)
	return s
}
function ucload(f,   l, p, k, v, q, rest, r2, sec, opt, n, a, i, j) {
	while ((getline l < f) > 0) {
		l = clean(l); p = index(l, "="); if (!p) continue
		k = substr(l, 1, p - 1); v = substr(l, p + 1)
		q = index(k, "."); rest = substr(k, q + 1); r2 = index(rest, ".")
		if (r2 == 0) { UT[k] = v; US[++UNS] = k; continue }
		sec = substr(k, 1, q + r2 - 1); opt = substr(rest, r2 + 1)
		if (!((sec, opt) in UO)) { UON[sec]++; UOL[sec, UON[sec]] = opt }
		if (substr(v, 1, 1) == "\047") {
			v = substr(v, 2, length(v) - 2); gsub(/\047\\\047\047/, "\002", v)
			n = split(v, a, "\047 \047")
			for (i = 1; i <= n; i++) gsub(/\002/, "\047", a[i])
			UO[sec, opt] = a[1]; UC[sec, opt] = n
			j = a[1]; for (i = 2; i <= n; i++) j = j "\001" a[i]
			UV[sec, opt] = j
		} else { UO[sec, opt] = v; UV[sec, opt] = v; UC[sec, opt] = 1 }
	}
	close(f)
}
'

KA_SEP=$(printf '\001')
KA_NL='
'
KA_WS=" 	
"

ka_esc() {
	A_lim=${1:-0} ka_awk '{ if (ENVIRON["A_lim"] > 0 && (n += length($0) + 1) > ENVIRON["A_lim"]) { if (NR == 1) o = esc(substr($0, 1, ENVIRON["A_lim"])); exit } o = o (NR > 1 ? "\n" : "") esc($0) } END { printf "%s", o }'
}

ka_param() {
	KA_PV=""
	ka_r=$KA_PARAMS
	while :; do
		case $ka_r in
		*\"$1\"*) ka_r=${ka_r#*\"$1\"} ;;
		*) return 1 ;;
		esac
		ka_r=${ka_r#"${ka_r%%[!$KA_WS]*}"}
		case $ka_r in
		:*) ka_r=${ka_r#:}; break ;;
		esac
	done
	ka_r=${ka_r#"${ka_r%%[!$KA_WS]*}"}
	case $ka_r in
	\"*) ka_r=${ka_r#\"}; KA_PV=${ka_r%%\"*} ;;
	*) KA_PV=${ka_r%%[,\}$KA_WS]*} ;;
	esac
	return 0
}

ka_fail() {
	ka_up
	printf '{"v":1,"agent":"%s","up":%s,"error":{"code":"%s","message":"%s"}}\n' "$KA_VER" "$KA_UP" "$1" "$2" > "$T/fail"
	exit 0
}

ka_is_mac() {
	case $1 in
	[[:xdigit:]][[:xdigit:]]:[[:xdigit:]][[:xdigit:]]:[[:xdigit:]][[:xdigit:]]:[[:xdigit:]][[:xdigit:]]:[[:xdigit:]][[:xdigit:]]:[[:xdigit:]][[:xdigit:]]) ;;
	*) return 1 ;;
	esac
}

ka_is_int() {
	case "$1" in
	''|*[!0-9]*) return 1 ;;
	esac
	[ ${#1} -le 6 ] && [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

ka_is_wifi_id() {
	printf '%s' "$1" | grep -Eq '^[]A-Za-z0-9_@[-]{1,64}$'
}

ka_is_host() {
	[ ${#1} -le 253 ] && printf '%s' "$1" | grep -Eq '^[A-Za-z0-9.:][A-Za-z0-9.:-]*$'
}

ka_is_grep() {
	printf '%s' "$1" | grep -Eq '^[A-Za-z0-9 ._:-]{1,40}$'
}

ka_is_rev() {
	[ ${#1} -eq 32 ] && case $1 in *[!0-9a-f]*) return 1 ;; esac
}

ka_has_bin() {
	for ka_d in /usr/sbin /usr/bin /sbin /bin; do
		[ -x "$KA_ROOT$ka_d/$1" ] && return 0
	done
	return 1
}

ka_ver() {
	KA_VER=0.0.0
	for ka_f in "$KA_ROOT/usr/share/keystone-agent/version" "$KA_LIB/version"; do
		[ -f "$ka_f" ] || continue
		read -r ka_v < "$ka_f"
		case $ka_v in
		''|*[!0-9A-Za-z.+_-]*) ;;
		*) KA_VER=$ka_v; return ;;
		esac
	done
}

ka_up() {
	read -r KA_UP _ 2>/dev/null < "$KA_ROOT/proc/uptime"
	case $KA_UP in
	''|*[!0-9.]*) KA_UP=0.00 ;;
	esac
}

ka_err() {
	printf '%s %s\n' "$1" "$2" >> "$T/errors"
}

ka_fetch() {
	[ -f "$T/$1.fail" ] && return 1
	[ -s "$T/$1.raw" ] && return 0
	ka_p=$4
	[ -n "$ka_p" ] || ka_p='{}'
	"$UBUS" -t 3 call "$2" "$3" "$ka_p" > "$T/$1.raw" 2>/dev/null
	case $? in
	0) [ -s "$T/$1.raw" ] && return 0; ka_ec=bad_data ;;
	7) ka_ec=timeout ;;
	4) ka_ec=missing ;;
	6) ka_ec=denied ;;
	*) ka_ec=bad_data ;;
	esac
	[ "$5" = - ] || ka_err "${5:-$1}" $ka_ec
	: > "$T/$1.raw"
	: > "$T/$1.fail"
	return 1
}

ka_uci_show() {
	"$UCI" -q show "$1" 2>/dev/null
}

ka_awk() {
	ka_prog=$1; shift
	LC_ALL=C awk "$KA_PRE
$ka_prog" "$@"
}

ka_timed() {
	ka_tl=$1; shift
	KA_TIMEDOUT=""
	"$@" &
	ka_tp=$!
	( sleep "$ka_tl"; kill "$ka_tp" ) >/dev/null 2>&1 &
	ka_tw=$!
	wait "$ka_tp"
	ka_rc=$?
	if kill "$ka_tw" 2>/dev/null; then :; else KA_TIMEDOUT=1; fi
	return $ka_rc
}

ka_errors_json() {
	awk '{ e[$1] = $2 } END { o = ""; for (k in e) o = o (o == "" ? "" : ",") "\"" k "\":\"" e[k] "\""; print o }' "$T/errors"
}

ka_run() {
	KA_METHOD=$1
	case "$KA_METHOD" in
	info|home|router|network|devices|device|wifi|wifi_key|modem|traffic|module|diag) ;;
	*) ka_fail bad_param "unknown method" ;;
	esac
	ka_rev=""
	ka_param rev && ka_is_rev "$KA_PV" && ka_rev=$KA_PV
	type "ka_check_$KA_METHOD" >/dev/null 2>&1 && "ka_check_$KA_METHOD"
	"ka_m_$KA_METHOD" > "$T/data"
	[ -s "$T/data" ] || exit 1
	set -- $(md5sum < "$T/data")
	ka_up
	ka_head="{\"v\":1,\"agent\":\"$KA_VER\",\"up\":$KA_UP,\"rev\":\"$1\""
	if [ "$ka_rev" = "$1" ] && [ "$KA_METHOD" != wifi_key ] && [ "$KA_METHOD" != diag ]; then
		printf '%s,"same":true}\n' "$ka_head"
		return
	fi
	printf '%s,"data":' "$ka_head"
	while IFS= read -r ka_l || [ -n "$ka_l" ]; do
		printf '%s' "$ka_l"
	done < "$T/data"
	[ -s "$T/errors" ] && printf ',"errors":{%s}' "$(ka_errors_json)"
	printf '}\n'
}

ka_internal() {
	ka_up
	ka_o="{\"v\":1,\"agent\":\"$KA_VER\",\"up\":$KA_UP,\"error\":{\"code\":\"internal\",\"message\":\"internal error\"}}"
}

ka_main() {
	for ka_d in "$KA_STATE"/t.*; do
		[ -d "$ka_d" ] && ! kill -0 "${ka_d##*/t.}" 2>/dev/null && rm -rf "$ka_d"
	done
	T=$KA_STATE/t.$$
	export T
	mkdir "$T" 2>/dev/null || { rm -rf "$T"; mkdir -p "$T" 2>/dev/null; } || { ka_internal; printf '%s\n' "$ka_o"; return; }
	KA_PARAMS=$2
	ka_ver
	( ka_run "$1" ) > "$T/out" 2>/dev/null
	ka_o=""
	if [ -s "$T/fail" ]; then
		read -r ka_o < "$T/fail"
	else
		{ read -r ka_o && ! read -r ka_x; } < "$T/out"
		case $ka_o in
		'{'*'}') ;;
		*) ka_o="" ;;
		esac
	fi
	[ -n "$ka_o" ] || ka_internal
	printf '%s\n' "$ka_o"
	rm -rf "$T"
}
