#!/bin/sh

KA_MFN='
function cl(v) {
	gsub(/&deg;C?/, "", v); gsub(/&[a-z]+;/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v)
	if (v == "-" || v == "--" || v == "N/A" || v == "n/a") return ""
	return v
}
function nm(v) { v = cl(v); if (match(v, /^-?[0-9]+(\.[0-9]+)?/)) return substr(v, RSTART, RLENGTH); return "" }
function modeof(t,   u, lte, nr) {
	u = toupper(t)
	if (u == "" ) return ""
	lte = (u ~ /LTE|B[0-9]+/); nr = (u ~ /NR|5G|N[0-9][0-9]+/)
	if (u ~ /NR5G-SA|5G-SA|[^N]SA([^A-Z]|$)/ && u !~ /NSA/) return "5g_sa"
	if (u ~ /NSA|EN-DC|ENDC/ || (lte && nr && u ~ /NR/)) return "5g_nsa"
	if (u ~ /5G/) return "5g_sa"
	if (u ~ /LTE/) return "4g"
	if (u ~ /WCDMA|UMTS|HSPA|HSDPA|3G/) return "3g"
	if (u ~ /GSM|EDGE|GPRS|2G/) return "2g"
	if (u ~ /^B[0-9]/) return "4g"
	return ""
}
function dur(v,   d, a, n) {
	v = cl(v); if (v == "") return ""
	if (match(v, /^[0-9]+d/)) { d = substr(v, 1, RLENGTH - 1) + 0; sub(/^[0-9]+d,? */, "", v) } else d = 0
	n = split(v, a, ":")
	if (n == 3) return d * 86400 + a[1] * 3600 + a[2] * 60 + a[3]
	return ""
}
function simst(v) {
	v = cl(v); if (v == "") return ""
	if (v ~ /^miss/) return "missing"
	if (v == "ready") return "ready"
	if (v ~ /PIN|PUK|password/) return "locked"
	return "unknown"
}
function sim5(reg, ic, im) {
	reg = tolower(reg)
	if (reg ~ /not inserted|no profile/) return "missing"
	if (reg ~ /pin|puk|password/) return "locked"
	if (reg ~ /failure|wrong|busy/) return "error"
	if (reg ~ /^[0-9]+$/ || ic != "" || im != "") return "ready"
	return ""
}
function bw(v) { if (match(v, /@ *[0-9.]+/)) { v = substr(v, RSTART + 1, RLENGTH - 1); gsub(/ /, "", v); return v } return "" }
function bnd(v) { v = cl(v); if (v == "") return ""; sub(/[ (@].*$/, "", v); return v }
function ratof(b) { return b ~ /^[nN][0-9]/ ? "nr" : "lte" }
function cell(role, band, ea, pci, w, a, b, c, d) { return "c\t" role "\t" ratof(band) "\t" band "\t" nm(ea) "\t" nm(pci) "\t" w "\t" nm(a) "\t" nm(b) "\t" nm(c) "\t" nm(d) }
'

ka_modem_pick() {
	ka_mid=$1
	KA_MID=""
	case "$KA_MSRC" in
	5gmodem)
		while read -r ka_f; do
			ka_b=${ka_f##*/metrics_}
			ka_b=${ka_b%.json}
			if [ -z "$ka_mid" ] || [ "$ka_mid" = "$ka_b" ]; then
				KA_MFILE=$ka_f
				KA_MID=$ka_b
				break
			fi
		done < "$T/m5.list"
		;;
	qmodem|qmodem_script|modemmanager)
		ka_modem_ids
		while IFS="	" read -r ka_b _; do
			if [ -z "$ka_mid" ] || [ "$ka_mid" = "$ka_b" ]; then
				KA_MID=$ka_b
				break
			fi
		done <<EOF
$KA_MIDS
EOF
		;;
	esac
	[ -n "$KA_MID" ]
}

ka_modem_cache_get() {
	ka_ck="$KA_STATE/modem.$KA_MSRC.${1:-first}.${KA_FULL:-false}."
	ka_cold=""
	read -r ka_now _ 2>/dev/null < "$KA_ROOT/proc/uptime"
	ka_now=${ka_now%%.*}
	for ka_f in "$ka_ck"*; do
		[ -f "$ka_f" ] || continue
		ka_cold=$ka_f
		ka_rest=${ka_f#"$ka_ck"}
		ka_ts=${ka_rest##*.}
		case "$ka_ts$ka_now" in ''|*[!0-9]*) continue ;; esac
		[ $((ka_now - ka_ts)) -ge 0 ] && [ $((ka_now - ka_ts)) -le 5 ] || continue
		KA_MID=${ka_rest%.*}
		cp "$ka_f" "$T/mod.kv" 2>/dev/null && [ -s "$T/mod.kv" ] && return 0
	done
	return 1
}

ka_modem_cache_put() {
	case "$ka_now" in ''|*[!0-9]*) return ;; esac
	ka_new="$ka_ck$KA_MID.$ka_now"
	while IFS= read -r ka_l; do
		printf '%s
' "$ka_l"
	done < "$T/mod.kv" > "$KA_STATE/.w.$$" 2>/dev/null
	mv -f "$KA_STATE/.w.$$" "$ka_new" 2>/dev/null
	[ -n "$ka_cold" ] && [ "$ka_cold" != "$ka_new" ] && rm -f "$ka_cold"
}

ka_modem_load() {
	[ -f "$T/mod.fail" ] && return 1
	[ -s "$T/mod.kv" ] && return 0
	ka_modem_source
	case "$KA_MSRC" in 5gmodem|none) ;; *) ka_modem_cache_get "$1" && return 0 ;; esac
	if [ "$KA_MSRC" = none ] || ! ka_modem_pick "$1"; then
		: > "$T/mod.fail"
		return 1
	fi
	case "$KA_MSRC" in
	5gmodem) ka_modem_5g ;;
	qmodem) ka_modem_qm ;;
	qmodem_script) ka_modem_qs ;;
	modemmanager) ka_modem_mm ;;
	esac > "$T/mod.kv"
	if [ ! -s "$T/mod.kv" ]; then
		ka_err modem bad_data
		: > "$T/mod.fail"
		return 1
	fi
	[ "$KA_MSRC" = 5gmodem ] || ka_modem_cache_put
	return 0
}

ka_modem_5g() {
	A_mfile=$KA_MFILE A_uci5g=""
	if [ "$KA_FULL" = true ]; then
		ka_uci_show 5gmodem > "$T/uci_5g.txt"
		A_uci5g=$T/uci_5g.txt
	fi
	export A_mfile A_uci5g
	ka_awk "$KA_MFN"'
	function g(k) { return cl(V["m/" k]) }
	BEGIN {
		loadj(ENVIRON["A_mfile"], "m")
		print "s\toperator\t" g("operator_name")
		print "s\tmcc\t" g("operator_mcc"); print "s\tmnc\t" g("operator_mnc")
		print "s\troaming\t" g("roaming")
		m = modeof(g("mode")); print "s\tmode\t" m
		print "s\tsignal_pct\t" nm(g("signal"))
		print "s\trsrp\t" nm(g("rsrp")); print "s\trsrq\t" nm(g("rsrq")); print "s\tsinr\t" nm(g("sinr")); print "s\trssi\t" nm(g("rssi"))
		ip = g("ipaddr"); print "s\tconnected\t" (ip != "" ? 1 : 0); print "s\tipv4\t" ip
		ct = nm(g("conn_time_sec")); if (ct == "") ct = dur(g("conn_time")); print "s\tconn_time\t" ct
		print "s\tapn\t" g("iface_apn"); print "s\ttemp\t" nm(g("mtemp"))
		print "i\tname\t" g("modem"); print "i\tfirmware\t" g("firmware"); print "i\timei\t" g("imei")
		print "i\tslot\t" nm(g("simslot")); print "i\ticcid\t" g("iccid")
		print "i\tstate\t" sim5(g("registration"), g("iccid"), g("imsi"))
		pb = bnd(g("pband"))
		if (pb != "") { print "b\t" pb; print cell(ratof(pb) == "nr" ? "nr" : "pcell", pb, g("earfcn"), g("pci"), bw(g("pband")), g("rsrp"), g("rsrq"), g("sinr"), g("rssi")) }
		for (n = 1; n <= 8; n++) {
			sb = bnd(g("s" n "band")); if (sb == "") continue
			print "b\t" sb
			print cell(ratof(sb) == "nr" ? "nr" : "scell", sb, g("s" n "earfcn"), g("s" n "pci"), bw(g("s" n "band")), g("s" n "rsrp"), g("s" n "rsrq"), g("s" n "sinr"), g("s" n "rssi"))
		}
		if (ENVIRON["A_uci5g"] != "") {
			ucload(ENVIRON["A_uci5g"]); p = g("path"); gsub(/[^A-Za-z0-9]/, "_", p); p = "5gmodem.m_" p
			if (UT[p] != "") {
				print "l	known"
				n = split(UO[p, "celllock"], a, " ")
				if (n >= 3 && a[1] == "cell" && isnum(a[2]) && isnum(a[3])) print "l	cell	lte	" a[2] "	" a[3]
			}
		}
		nk = keys("m", ks)
		for (i = 1; i <= nk; i++) {
			k = ks[i]
			if (k == "imei" || k == "imsi" || k == "neighbors" || (("m/" k "/@") in V) || (("m/" k "/#") in V)) continue
			v = g(k); if (v == "") continue
			print "r\t" k "\t" v
		}
	}'
}

ka_modem_qm_parse() {
	ka_awk "$KA_MFN"'
	BEGIN {
		T = ENVIRON["T"]
		loadj(T "/ci.raw", "ci"); loadj(T "/cb.raw", "cb")
		n = cnt("ci/modem_info")
		for (i = 0; i < n; i++) {
			k = tolower(V["ci/modem_info/" i "/key"]); v = V["ci/modem_info/" i "/value"]
			if (V["ci/modem_info/" i "/key"] == v) continue
			K[k] = v
			rk[++nr] = V["ci/modem_info/" i "/key"]; rv[nr] = v
		}
		mode = V["cb/current_band/network_mode"]; if (mode == "") mode = K["network_mode"]
		op = K["isp"]; if (op == "") op = K["operator"]
		print "s\toperator\t" cl(op)
		print "s\tmode\t" modeof(mode)
		print "s\trsrp\t" nm(K["rsrp"]); print "s\trsrq\t" nm(K["rsrq"]); print "s\tsinr\t" nm(K["sinr"]); print "s\trssi\t" nm(K["rssi"])
		print "s\ttemp\t" nm(K["temperature"])
		print "i\timei\t" cl(K["imei"]); print "i\ticcid\t" cl(K["iccid"])
		print "i	state	" simst(K["sim status"])
		if (ENVIRON["A_locks"] == "true") {
			loadj(T "/nc.raw", "nc"); loadj(T "/lb.raw", "lb")
			if (("nc/neighborcell/@") in V || ("lb/lockband/@") in V) print "l\tknown"
			ls = "nc/neighborcell/lockcell_status/"
			for (rat = 1; rat <= 2; rat++) {
				x = rat == 1 ? "LTE" : "NR"
				if (V[ls x] == "locked" && nm(V[ls x "_Freq"]) != "" && nm(V[ls x "_PCI"]) != "") print "l\tcell\t" tolower(x) "\t" nm(V[ls x "_Freq"]) "\t" nm(V[ls x "_PCI"])
			}
			nk = keys("lb/lockband", ck)
			for (i = 1; i <= nk; i++) {
				pf = ck[i] ~ /^(LTE|Lte)$/ ? "B" : ck[i] ~ /^NR/ ? "n" : ""
				if (pf == "") continue
				c = "lb/lockband/" ck[i] "/lock_band"
				for (j = 0; j < cnt(c); j++) if (nm(V[c "/" j]) != "") print "l\tband\t" pf nm(V[c "/" j])
			}
		}
		cn = cnt("cb/current_band/cells")
		for (i = 0; i < cn; i++) {
			p = "cb/current_band/cells/" i "/"
			role = V[p "role"]; rat = tolower(V[p "rat"])
			r = role == "pcc" ? "pcell" : role == "scc" ? "scell" : role == "nsa" ? "nr" : ""
			if (r == "") continue
			b = V[p "band_name"]; if (b == "") b = V[p "band"] != "" ? (rat == "nr" ? "n" : "B") V[p "band"] : ""
			if (b == "") continue
			print "b\t" b
			print "c\t" r "\t" (rat == "nr" ? "nr" : "lte") "\t" b "\t" nm(V[p "channel"]) "\t" nm(V[p "pci"]) "\t" nm(V[p "dl_bandwidth"]) "\t\t\t\t"
		}
		for (i = 1; i <= nr; i++) { v = cl(rv[i]); if (v == "" || tolower(rk[i]) == "imei") continue; print "r\t" rk[i] "\t" v }
	}'
}

ka_modem_qm() {
	ka_p="{\"config_section\":\"$KA_MID\"}"
	ka_fetch ci qmodem cell_info "$ka_p" modem || true
	ka_fetch cb qmodem get_current_band "$ka_p" modem || true
	if [ "$KA_FULL" = true ]; then
		ka_fetch nc qmodem get_neighborcell "$ka_p" - || true
		ka_fetch lb qmodem get_lockband "$ka_p" - || true
	fi
	[ -s "$T/ci.raw" ] || [ -s "$T/cb.raw" ] || return 0
	A_locks=$KA_FULL
	export A_locks
	ka_modem_qm_parse
}

ka_modem_qs() {
	ka_qs="$KA_ROOT/usr/share/qmodem/modem_ctrl.sh"
	ka_timed 4 sh "$ka_qs" cell_info "$KA_MID" > "$T/ci.raw" 2>/dev/null
	if [ -z "$KA_TIMEDOUT" ]; then
		ka_timed 4 sh "$ka_qs" get_current_band "$KA_MID" > "$T/cb.raw" 2>/dev/null
	fi
	if [ "$KA_FULL" = true ] && [ -z "$KA_TIMEDOUT" ]; then
		ka_timed 4 sh "$ka_qs" get_neighborcell "$KA_MID" > "$T/nc.raw" 2>/dev/null
		[ -n "$KA_TIMEDOUT" ] || ka_timed 4 sh "$ka_qs" get_lockband "$KA_MID" > "$T/lb.raw" 2>/dev/null
	fi
	[ -s "$T/ci.raw" ] || [ -s "$T/cb.raw" ] || return 0
	A_locks=$KA_FULL
	export A_locks
	ka_modem_qm_parse
}

ka_modem_mm() {
	ka_timed 4 mmcli -m "$KA_MID" -K > "$T/mm.txt" 2>/dev/null
	tr -d '\000-\010\013-\037\177' < "$T/mm.txt" | ka_awk "$KA_MFN"'
	BEGIN { FS = " *: *" }
	{ K[$1] = $2 }
	END {
		print "s\toperator\t" cl(K["modem.3gpp.operator-name"])
		print "s\tsignal_pct\t" nm(K["modem.generic.signal-quality.value"])
		print "s\tmode\t" modeof(K["modem.generic.access-technologies.value[1]"])
		print "i\tname\t" cl(K["modem.generic.model"]); print "i\tfirmware\t" cl(K["modem.generic.revision"])
		print "i\timei\t" cl(K["modem.3gpp.imei"])
		ur = K["modem.generic.unlock-required"]
		st = K["modem.generic.state-failed-reason"] ~ /sim-missing/ ? "missing" : ur ~ /^sim-p[iu]n/ ? "locked" : K["modem.generic.sim"] != "" && K["modem.generic.sim"] != "--" ? "ready" : ""
		print "i\tstate\t" st
	}'
}

ka_modem_temp() {
	ka_modem_load "" || return 0
	while IFS="	" read -r ka_k ka_n ka_v; do
		if [ "$ka_k$ka_n" = stemp ]; then
			A_mt=$ka_v
			return 0
		fi
	done < "$T/mod.kv"
}

ka_modem_build() {
	A_what=$1 A_full=$2 A_src=$KA_MSRC A_id=$KA_MID
	export A_what A_full A_src A_id
	ka_awk '
	function summary(   o, i) {
		o = ""
		o = adds(o, "operator", S["operator"]); o = adds(o, "mcc", S["mcc"]); o = adds(o, "mnc", S["mnc"])
		if (S["roaming"] != "") o = addb(o, "roaming", S["roaming"] == "1")
		o = addj(o, "mode", S["mode"])
		o = addn(o, "signal_pct", S["signal_pct"]); o = addn(o, "rsrp", S["rsrp"]); o = addn(o, "rsrq", S["rsrq"]); o = addn(o, "sinr", S["sinr"]); o = addn(o, "rssi", S["rssi"])
		if (nb > 0) { bl = ""; for (i = 1; i <= nb; i++) bl = bl (bl == "" ? "" : ",") str(B[i]); o = add(o, "bands", "[" bl "]") }
		if (S["connected"] != "") o = addb(o, "connected", S["connected"] == "1")
		o = addn(o, "conn_time", S["conn_time"]); o = adds(o, "ipv4", S["ipv4"]); o = adds(o, "apn", S["apn"]); o = addn(o, "temp", S["temp"])
		return o
	}
	BEGIN { FS = "\t" }
	$1 == "s" { S[$2] = $3 }
	$1 == "b" { if (!($2 in seen)) { seen[$2] = 1; B[++nb] = $2 } }
	$1 == "c" { C[++nc] = $0 }
	$1 == "i" { I[$2] = $3 }
	$1 == "r" { RK[++nr] = $2; RV[nr] = $3 }
	$1 == "l" { if ($2 == "known") lk = 1; else if ($2 == "band") LB[++nlb] = $3; else LC[++nlc] = $3 "	" $4 "	" $5 }
	END {
		if (ENVIRON["A_what"] == "summary") { print "{" summary() "}"; exit }
		o = add("", "source", jstr(ENVIRON["A_src"]))
		o = adds(o, "id", ENVIRON["A_id"]); o = adds(o, "name", I["name"]); o = adds(o, "firmware", I["firmware"])
		if (ENVIRON["A_full"] == "true") o = adds(o, "imei", I["imei"])
		o = add(o, "summary", "{" summary() "}")
		cl2 = ""
		for (i = 1; i <= nc; i++) {
			split(C[i], f, "\t")
			e = add("", "role", jstr(f[2])); e = add(e, "rat", jstr(f[3])); e = adds(e, "band", f[4])
			e = addn(e, "earfcn", f[5]); e = addn(e, "pci", f[6]); e = addn(e, "bandwidth_mhz", f[7])
			e = addn(e, "rsrp", f[8]); e = addn(e, "rsrq", f[9]); e = addn(e, "sinr", f[10]); e = addn(e, "rssi", f[11])
			cl2 = cl2 (cl2 == "" ? "" : ",") "{" e "}"
		}
		o = add(o, "cells", "[" cl2 "]")
		s = ""; s = addn(s, "slot", I["slot"]); s = adds(s, "iccid", I["iccid"]); s = adds(s, "state", I["state"])
		if (s != "") o = add(o, "sim", "{" s "}")
		if (lk) {
			bl = ""; for (i = 1; i <= nlb; i++) bl = bl (bl == "" ? "" : ",") str(LB[i])
			cl3 = ""
			for (i = 1; i <= nlc; i++) { split(LC[i], f, "\t"); e = add("", "rat", jstr(f[1])); e = add(e, "earfcn", f[2]); e = add(e, "pci", f[3]); cl3 = cl3 (cl3 == "" ? "" : ",") "{" e "}" }
			o = add(o, "locks", "{\"bands\":[" bl "],\"cells\":[" cl3 "]}")
		}
		r = ""; sz = 0
		for (i = 1; i <= nr; i++) {
			if (RK[i] ~ /[^A-Za-z0-9_.-]/) continue
			x = "\"" RK[i] "\":" str(RV[i]); sz += length(x)
			if (sz > 8000) break
			r = r (r == "" ? "" : ",") x
		}
		o = add(o, "raw", "{" r "}")
		print "{" o "}"
	}' "$T/mod.kv"
}

ka_check_modem() {
	KA_FULL=false
	if ka_param full; then
		case "$KA_PV" in
		true) KA_FULL=true ;;
		false|"") ;;
		*) ka_fail bad_param "full must be true or false" ;;
		esac
	fi
	KA_REQID=""
	if ka_param id; then
		case "$KA_PV" in
		''|*[!A-Za-z0-9_.@-]*) ka_fail bad_param "id is not valid" ;;
		esac
		[ ${#KA_PV} -le 64 ] || ka_fail bad_param "id is not valid"
		KA_REQID=$KA_PV
	fi
}

ka_m_modem() {
	ka_modem_source
	if [ "$KA_MSRC" = none ]; then
		printf '{"source":"none"}'
		return
	fi
	ka_modem_ids
	case "$KA_NL$KA_MIDS" in
	*"$KA_NL$KA_REQID	"*) ;;
	*) [ -z "$KA_REQID" ] || ka_fail not_found "no such modem" ;;
	esac
	if ka_modem_load "$KA_REQID"; then
		ka_modem_build all "$KA_FULL"
	else
		printf '{"source":"%s"}' "$KA_MSRC"
	fi
}
