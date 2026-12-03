#!/bin/sh

ka_ulist() {
	[ -n "${KA_UL+x}" ] || KA_UL=$("$UBUS" -t 3 list 2>/dev/null)
}

ka_has_obj() {
	ka_ulist
	case "$KA_NL$KA_UL$KA_NL" in
	*"$KA_NL$1$KA_NL"*) return 0 ;;
	esac
	return 1
}

ka_sysinfo() {
	ka_fetch sysinfo system info '' router
}

ka_board() {
	ka_fetch sysboard system board '' info
}

ka_modem_source() {
	[ -n "$KA_MSRC" ] && return
	KA_MSRC=none
	: > "$T/m5.list"
	read -r ka_now _ 2>/dev/null < "$KA_ROOT/proc/uptime"
	ka_now=${ka_now%%.*}
	for ka_f in "$KA_ROOT"/tmp/5gmodem/metrics_*.json; do
		[ -f "$ka_f" ] || continue
		{ read -r ka_st < "${ka_f%.json}.stamp"; } 2>/dev/null
		ka_st=${ka_st%%.*}
		case "$ka_st$ka_now" in ''|*[!0-9]*) continue ;; esac
		[ $((ka_now - ka_st)) -lt 300 ] && printf '%s\n' "$ka_f" >> "$T/m5.list"
	done
	if [ -s "$T/m5.list" ]; then
		KA_MSRC=5gmodem
	elif ka_has_obj qmodem; then
		KA_MSRC=qmodem
	elif [ -f "$KA_ROOT/usr/share/qmodem/modem_ctrl.sh" ]; then
		KA_MSRC=qmodem_script
	elif ka_has_bin mmcli; then
		KA_MSRC=modemmanager
	fi
}

ka_modem_ids() {
	[ -n "${KA_MIDS+x}" ] && return
	ka_modem_source
	KA_MIDS=""
	case "$KA_MSRC" in
	5gmodem)
		while read -r ka_f; do
			ka_id=${ka_f##*/metrics_}
			ka_lb=""
			while IFS= read -r ka_l; do
				case $ka_l in
				'"modem":"'*) ka_lb=${ka_l#'"modem":"'}; ka_lb=${ka_lb%%\"*}; break ;;
				esac
			done < "$ka_f"
			KA_MIDS="$KA_MIDS${KA_MIDS:+$KA_NL}${ka_id%.json}	$ka_lb"
		done < "$T/m5.list"
		;;
	qmodem|qmodem_script)
		KA_MIDS=$(ka_uci_show qmodem | while IFS= read -r ka_l; do
			case $ka_l in
			qmodem.*=modem-device)
				ka_l=${ka_l#qmodem.}; ka_l=${ka_l%=modem-device}
				case $ka_l in *.*) ;; *) printf '%s\t\n' "$ka_l" ;; esac
				;;
			esac
		done)
		;;
	modemmanager)
		ka_timed 4 mmcli -L > "$T/mm.list" 2>/dev/null
		while IFS= read -r ka_l; do
			case $ka_l in
			*ModemManager1/Modem/[0-9]*)
				ka_l=${ka_l#*ModemManager1/Modem/}
				ka_id=${ka_l%% *}
				ka_lb=${ka_l#"$ka_id"}
				KA_MIDS="$KA_MIDS${KA_MIDS:+$KA_NL}$ka_id	${ka_lb# }"
				;;
			esac
		done < "$T/mm.list"
		;;
	esac
}

ka_pkg() {
	if ka_has_bin apk; then
		printf apk
	elif ka_has_bin opkg; then
		printf opkg
	else
		printf none
	fi
}

ka_fw() {
	if ka_has_bin fw4; then
		printf fw4
	else
		printf fw3
	fi
}

ka_subscribe() {
	if grep -q subscribe "$KA_ROOT/usr/lib/uhttpd_ubus.so" 2>/dev/null; then
		printf true
	else
		printf false
	fi
}

ka_info_sets() {
	ka_ulist
	printf '%s\n' "$KA_UL" | awk -v want="luci-rpc luci iwinfo qmodem luci.bandix luci.wol luci.advanced-reboot fxs modem-sip aw1000-voice tailscale mwan3 keystone.history keystone.alerts keystone.devices keystone.cellguard" '
	BEGIN { n = split(want, w, " ") }
	{ h[$0] = 1 }
	/^hostapd\./ { ha = 1 }
	END {
		for (i = 1; i <= n; i++) if (w[i] in h) o = o (o == "" ? "" : ",") "\"" w[i] "\""
		if (ha) o = o (o == "" ? "" : ",") "\"hostapd\""
		print "ubus " o
	}'
	ka_o=""
	for ka_x in wireless dhcp firewall qmodem 5gmodem sqm adguardhome ddns openvpn wireguard tailscale passwall passwall2 nextdns cloudflared https-dns-proxy stubby smartdns nlbwmon bandix keystone-history keystone-alerts; do
		if [ "$ka_x" = wireguard ]; then
			case $(ka_uci_show network) in
			*".proto='wireguard'"*) ;;
			*) continue ;;
			esac
		else
			[ -s "$KA_ROOT/etc/config/$ka_x" ] || continue
		fi
		ka_o="$ka_o${ka_o:+,}\"$ka_x\""
	done
	printf 'configs %s\n' "$ka_o"
	ka_o=""
	for ka_x in ookla-speedtest etherwake fw_printenv sysupgrade nlbw mmcli tailscale AdGuardHome traceroute nslookup; do
		ka_has_bin "$ka_x" && ka_o="$ka_o${ka_o:+,}\"$ka_x\""
	done
	printf 'bins %s\n' "$ka_o"
}

ka_m_info() {
	ka_board
	ka_modem_ids
	ka_info_sets > "$T/info.sets"
	[ -n "$KA_MIDS" ] && printf '%s
' "$KA_MIDS" > "$T/modems.tsv"
	A_pkg=$(ka_pkg) A_fw=$(ka_fw) A_msrc=$KA_MSRC A_sub=$(ka_subscribe)
	export A_pkg A_fw A_msrc A_sub
	ka_awk '
	BEGIN {
		T = ENVIRON["T"]
		loadj(T "/sysboard.raw", "sysboard")
		sysboard(); r = RE; b = BO
		o = add("", "api", "[1]")
		o = add(o, "methods", "[\"info\",\"home\",\"devices\",\"device\",\"wifi\",\"wifi_key\",\"modem\",\"router\",\"network\",\"traffic\",\"module\",\"diag\"]")
		if (r != "") o = add(o, "release", "{" r "}")
		if (b != "") o = add(o, "board", "{" b "}")
		o = add(o, "pkg", jstr(ENVIRON["A_pkg"]))
		o = add(o, "firewall", jstr(ENVIRON["A_fw"]))
		o = add(o, "modem", jstr(ENVIRON["A_msrc"]))
		ms = ""
		while ((getline l < (T "/modems.tsv")) > 0) {
			p = index(l, "\t"); id = substr(l, 1, p - 1); lb = substr(l, p + 1)
			if (lb == "" || lb == "-") lb = id
			e = add("", "id", str(id)); e = add(e, "label", str(lb))
			ms = ms (ms == "" ? "" : ",") "{" e "}"
		}
		if (ms != "") o = add(o, "modems", "[" ms "]")
		while ((getline l < (T "/info.sets")) > 0) { p = index(l, " "); a[substr(l, 1, p - 1)] = substr(l, p + 1) }
		o = add(o, "ubus", "[" a["ubus"] "]")
		o = add(o, "configs", "[" a["configs"] "]")
		o = add(o, "bins", "[" a["bins"] "]")
		o = add(o, "subscribe", ENVIRON["A_sub"])
		print "{" o "}"
	}'
}

ka_cpu_sample() {
	read -r _ ka_c1 ka_c2 ka_c3 ka_c4 ka_c5 ka_c6 ka_c7 ka_c8 ka_c9 ka_c10 2>/dev/null < "$KA_ROOT/proc/stat" || return
	ka_cur="$((ka_c1 + ka_c2 + ka_c3 + ka_c4 + ka_c5 + ka_c6 + ka_c7 + ka_c8 + ka_c9 + ka_c10)) $((ka_c4 + ka_c5))"
}

ka_cpu() {
	A_cpu=""
	read -r ka_now _ 2>/dev/null < "$KA_ROOT/proc/uptime"
	ka_now=${ka_now%%.*}
	ka_cpu_sample || return 0
	ka_old=""
	if [ -f "$KA_STATE/cpu" ]; then
		read -r ka_t0 ka_a0 ka_b0 < "$KA_STATE/cpu"
		case "$ka_t0$ka_now" in
		''|*[!0-9]*) ;;
		*)
			ka_age=$((ka_now - ka_t0))
			[ $ka_age -ge 1 ] && [ $ka_age -le 30 ] && ka_old="$ka_a0 $ka_b0"
			;;
		esac
	fi
	if [ -z "$ka_old" ]; then
		ka_old=$ka_cur
		sleep 0.25 2>/dev/null || sleep 1
		ka_cpu_sample
	fi
	printf '%s %s\n' "$ka_now" "$ka_cur" > "$KA_STATE/cpu" 2>/dev/null
	set -- $ka_old $ka_cur
	ka_dt=$(($3 - $1))
	[ $ka_dt -gt 0 ] || return 0
	ka_p=$(((2000 * (ka_dt - ($4 - $2)) + ka_dt) / (2 * ka_dt)))
	A_cpu=$((ka_p / 10)).$((ka_p % 10))
}

ka_temps() {
	( cd "$KA_ROOT/sys/class" 2>/dev/null || exit 0
	set --
	for ka_g in thermal/thermal_zone*/type thermal/thermal_zone*/temp hwmon/hwmon*/name hwmon/hwmon*/temp*_input hwmon/hwmon*/temp*_label; do
		[ -f "$ka_g" ] && set -- "$@" "$ka_g"
	done
	[ $# -gt 0 ] || exit 0
	awk '
	FNR == 1 { n = split(FILENAME, p, "/"); file = p[n]; dir = p[n - 1]; kind = p[n - 2] }
	{
		if (kind == "thermal") { if (file == "type") ty[dir] = $0; else tv[dir] = $0 }
		else if (file == "name") hn[dir] = $0
		else if (file ~ /_input$/) { hv[dir "/" file] = $0; ho[++hc] = dir "/" file }
		else if (file ~ /_label$/) { f2 = file; sub(/_label$/, "_input", f2); hl[dir "/" f2] = $0 }
	}
	END {
		for (d in tv) if (tv[d] ~ /^-?[0-9]+$/) {
			nm = ty[d] != "" ? ty[d] : d
			key = nm; gsub(/-/, "_", key); seen[key] = 1
			print nm "\t" sprintf("%.1f", tv[d] / 1000) "\tthermal"
		}
		for (i = 1; i <= hc; i++) {
			k = ho[i]; split(k, q, "/"); d = q[1]
			if (hv[k] !~ /^-?[0-9]+$/) continue
			nm = hl[k] != "" ? hl[k] : (hn[d] != "" ? hn[d] : d)
			key = nm; gsub(/-/, "_", key)
			if (key in seen) continue
			if (++used[nm] > 1) nm = nm " " used[nm]
			print nm "\t" sprintf("%.1f", hv[k] / 1000) "\thwmon"
		}
	}' "$@" )
}

ka_lights() {
	ka_lt=""
	for ka_f in "$KA_ROOT"/sys/class/leds/*/brightness; do
		[ -f "$ka_f" ] || continue
		ka_lt=false
		read -r ka_v < "$ka_f"
		case $ka_v in
		''|*[!0-9]*) ;;
		*) [ "$ka_v" -gt 0 ] && { ka_lt=true; break; } ;;
		esac
	done
}

ka_m_router() {
	ka_sysinfo
	ka_board
	df -k > "$T/df.txt" 2>/dev/null
	: > "$T/blk.txt"
	while read -r ka_l; do
		case $ka_l in
		*" /mnt/"*)
			block info 2>/dev/null | tr -d '\000-\010\013-\037\177' > "$T/blk.txt"
			break
			;;
		esac
	done < "$T/df.txt"
	ka_temps > "$T/temps.tsv"
	ka_modem_source
	A_mt=""
	[ "$KA_MSRC" != none ] && ka_modem_temp
	ka_cpu
	ka_lights
	A_lt=$ka_lt
	A_cores=0
	while read -r ka_k _; do
		case $ka_k in
		cpu[0-9]*) A_cores=$((A_cores + 1)) ;;
		esac
	done 2>/dev/null < "$KA_ROOT/proc/stat"
	A_led=""
	if [ -s "$KA_ROOT/etc/config/ledstatus" ]; then
		ka_uci_show ledstatus > "$T/led.txt"
		A_led=$T/led.txt
	fi
	A_mounts="$KA_ROOT/proc/mounts"
	export A_mt A_cpu A_lt A_cores A_mounts A_led
	ka_awk '
	function pair(tot, used, mnt,   o) { o = add("", "total", tot * 1024); o = add(o, "used", used * 1024); return adds(o, "mount", mnt) }
	BEGIN {
		T = ENVIRON["T"]
		loadj(T "/sysboard.raw", "sysboard"); loadj(T "/sysinfo.raw", "sysinfo")
		sysboard(); r = RE; b = BO
		o = ""
		if (b != "") o = add(o, "board", "{" b "}")
		if (r != "") o = add(o, "release", "{" r "}")
		o = adds(o, "hostname", V["sysboard/hostname"])
		o = add(o, "uptime", isnum(V["sysinfo/uptime"]) ? V["sysinfo/uptime"] : 0)
		l = ""
		for (i = 0; i < 3; i++) { x = V["sysinfo/load/" i]; if (isnum(x)) l = l (l == "" ? "" : ",") sprintf("%.2f", x / 65536) }
		if (l != "") o = add(o, "load", "[" l "]")
		o = addn(o, "cpu_pct", ENVIRON["A_cpu"])
		c = ENVIRON["A_cores"] + 0
		o = add(o, "cores", c > 0 ? c : 1)
		memcalc()
		u = MT - MA; if (u < 0) u = 0
		m = add("", "total", MT); m = add(m, "used", u)
		m = addn(m, "cached", V["sysinfo/memory/cached"]); m = add(m, "available", MA)
		o = add(o, "mem", "{" m "}")
		ov = ""; tp = ""; root = ""; exl = ""
		while ((getline ln < (T "/df.txt")) > 0) {
			n = split(ln, f, " ")
			if (n < 6 || f[2] !~ /^[0-9]+$/) continue
			mm = f[n]
			if (mm == "/overlay") ov = pair(f[2], f[3], "/overlay")
			else if (mm == "/") root = pair(f[2], f[3], "/")
			else if (mm == "/tmp") tp = pair(f[2], f[3], "/tmp")
			else if (mm ~ /^\/mnt\//) exl = exl (exl == "" ? "" : "\n") mm "\t" f[2] "\t" f[3] "\t" f[1]
		}
		while ((getline ln < ENVIRON["A_mounts"]) > 0) { split(ln, f, " "); fsof[f[2]] = f[3] }
		while ((getline ln < (T "/blk.txt")) > 0) { d = ln; sub(/:.*/, "", d); if (match(ln, /LABEL="[^"]*"/)) lbof[d] = substr(ln, RSTART + 7, RLENGTH - 8) }
		if (ov == "") ov = root
		s = ""
		if (ov != "") s = add(s, "overlay", "{" ov "}")
		if (tp != "") s = add(s, "tmp", "{" tp "}")
		n = split(exl, e, "\n"); x = ""
		for (i = 1; i <= n; i++) {
			if (e[i] == "") continue
			split(e[i], g, "\t"); y = pair(g[2], g[3], g[1]); y = adds(y, "fs", fsof[g[1]]); y = adds(y, "label", lbof[g[4]])
			x = x (x == "" ? "" : ",") "{" y "}"
		}
		if (x != "") s = add(s, "external", "[" x "]")
		if (s != "") o = add(o, "storage", "{" s "}")
		tl = ""
		while ((getline ln < (T "/temps.tsv")) > 0) {
			split(ln, g, "\t")
			if (!isnum(g[2])) continue
			y = add("", "name", str(g[1])); y = add(y, "celsius", g[2]); y = add(y, "source", jstr(g[3]))
			tl = tl (tl == "" ? "" : ",") "{" y "}"
		}
		mt = ENVIRON["A_mt"]
		if (isnum(mt)) { y = add("", "name", jstr("modem")); y = add(y, "celsius", sprintf("%.1f", mt)); y = add(y, "source", jstr("modem")); tl = tl (tl == "" ? "" : ",") "{" y "}" }
		if (tl != "") o = add(o, "temps", "[" tl "]")
		lt = ""
		if (ENVIRON["A_lt"] != "") lt = add(lt, "on", ENVIRON["A_lt"])
		if (ENVIRON["A_led"] != "") {
			ucload(ENVIRON["A_led"]); ls = "ledstatus.settings"
			if (UT[ls] != "") { lt = addb(lt, "night", UO[ls, "night_enabled"] == "1"); lt = adds(lt, "night_start", UO[ls, "night_start"]); lt = adds(lt, "night_end", UO[ls, "night_end"]) }
		}
		if (lt != "") o = add(o, "lights", "{" lt "}")
		print "{" o "}"
	}'
}
