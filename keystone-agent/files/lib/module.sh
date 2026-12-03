#!/bin/sh

KA_CFGJ='
function secret(o) { return o ~ /^(key|password|private_key|preshared_key|auth_key|token)$/ || o ~ /_key$/ || o ~ /_password$/ }
BEGIN {
	T = ENVIRON["T"]; filt = ENVIRON["A_filter"]
	nc = split(ENVIRON["A_cfgs"], cn, " ")
	for (c = 1; c <= nc; c++) ucload(T "/cfg_" cn[c] ".txt")
	out = ""
	for (c = 1; c <= nc; c++) {
		body = ""; idx = 0
		for (s = 1; s <= UNS; s++) {
			sc = US[s]
			if (index(sc, cn[c] ".") != 1) continue
			nm = substr(sc, length(cn[c]) + 2); ty = UT[sc]
			ix = idx++
			if (filt == "vpn" && cn[c] == "network" && !(ty == "interface" && UO[sc, "proto"] ~ /^(wireguard|openvpn|vpnc|l2tp|pptp|tailscale)/) && ty !~ /^wireguard_/) continue
			e = add("", ".type", str(ty)); e = add(e, ".name", str(nm))
			if (nm ~ /^cfg[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$/) e = add(e, ".anonymous", "true"); else e = add(e, ".anonymous", "false")
			e = add(e, ".index", ix)
			for (j = 1; j <= UON[sc]; j++) {
				op = UOL[sc, j]
				if (op ~ /[^A-Za-z0-9_.-]/) continue
				if (secret(op)) { if (UO[sc, op] != "") e = add(e, op, "\"__set__\""); continue }
				if (UC[sc, op] > 1) e = add(e, op, jlist(UV[sc, op], "\001")); else e = add(e, op, str(UO[sc, op]))
			}
			body = add(body, nm, "{" e "}")
		}
		out = add(out, cn[c], "{" body "}")
	}
	print "{" out "}"
}
'

ka_check_module() {
	ka_param id || ka_fail bad_param "id is required"
	case "$KA_PV" in
	wireless|firewall|services|vpn|packages|backup|reboot|parental|diagnostics|sqm|adguard|logs|storage|system|passwall|phone|tools|bandix) KA_MODULE=$KA_PV ;;
	*) ka_fail bad_param "unknown module id" ;;
	esac
	KA_KIND=system
	KA_LINES=300
	KA_GREP=""
	if ka_param kind; then
		case "$KA_PV" in
		system|kernel) KA_KIND=$KA_PV ;;
		*) ka_fail bad_param "kind must be system or kernel" ;;
		esac
	fi
	if ka_param lines; then
		ka_is_int "$KA_PV" 1 1000 || ka_fail bad_param "lines must be 1 to 1000"
		KA_LINES=$KA_PV
	fi
	if ka_param grep; then
		ka_is_grep "$KA_PV" || ka_fail bad_param "grep has characters that are not allowed"
		KA_GREP=$KA_PV
	fi
}

ka_mod_supported() {
	case "$KA_MODULE" in
	wireless) [ -s "$KA_ROOT/etc/config/wireless" ] ;;
	firewall|parental) [ -s "$KA_ROOT/etc/config/firewall" ] ;;
	vpn) ka_has_bin wg || ka_has_bin tailscale || [ -s "$KA_ROOT/etc/config/openvpn" ] || [ -s "$KA_ROOT/etc/config/tailscale" ] || case $(ka_uci_show network) in *".proto='wireguard'"*) ;; *) false ;; esac ;;
	packages) ka_has_bin apk || ka_has_bin opkg ;;
	backup) ka_has_bin sysupgrade ;;
	reboot) ka_has_bin fw_printenv ;;
	sqm) [ -s "$KA_ROOT/etc/config/sqm" ] ;;
	adguard) [ -s "$KA_ROOT/etc/config/adguardhome" ] || ka_has_bin AdGuardHome ;;
	passwall) [ -s "$KA_ROOT/etc/config/passwall" ] || [ -s "$KA_ROOT/etc/config/passwall2" ] ;;
	phone) ka_has_obj fxs || ka_has_obj modem-sip || [ -s "$KA_ROOT/etc/config/modem-sip" ] ;;
	tools) ka_has_bin etherwake ;;
	bandix) [ -s "$KA_ROOT/etc/config/bandix" ] || ka_has_obj luci.bandix ;;
	*) return 0 ;;
	esac
}

ka_mod_cfgs() {
	A_filter=$1
	shift
	A_cfgs=""
	for ka_c in "$@"; do
		"$UCI" -q -X show "$ka_c" 2>/dev/null > "$T/cfg_$ka_c.txt"
		[ -s "$T/cfg_$ka_c.txt" ] && A_cfgs="$A_cfgs $ka_c"
	done
	export A_filter A_cfgs
	ka_awk "$KA_CFGJ"
}

ka_mod_df() {
	[ -f "$T/df.txt" ] || df -k 2>/dev/null | tr -d '\000-\010\013-\037\177' > "$T/df.txt"
}

ka_mod_installed() {
	if ka_has_bin apk; then
		apk info -v 2>/dev/null | head -n 2048 | awk '{ i = match($0, /-[0-9][^-]*(-r[0-9]+)?$/); if (i > 1) print substr($0, 1, i - 1) "\t" substr($0, i + 1) }'
	elif ka_has_bin opkg; then
		opkg list-installed 2>/dev/null | head -n 2048 | awk -F' - ' '{ print $1 "\t" $2 }'
	fi
}

ka_m_module() {
	ka_mod_supported || ka_fail unsupported "this router does not have that feature"
	ka_mod_status > "$T/mod.status"
	[ -s "$T/mod.status" ] || printf '{}' > "$T/mod.status"
	case "$KA_MODULE" in
	wireless) ka_cfgs=$(ka_mod_cfgs "" wireless) ;;
	firewall) ka_cfgs=$(ka_mod_cfgs "" firewall) ;;
	services) ka_cfgs=$(ka_mod_cfgs "" dhcp system ddns) ;;
	vpn) ka_cfgs=$(ka_mod_cfgs vpn network openvpn tailscale) ;;
	parental) ka_cfgs=$(ka_mod_cfgs "" firewall dhcp) ;;
	diagnostics) ka_cfgs=$(ka_mod_cfgs "" network) ;;
	sqm) ka_cfgs=$(ka_mod_cfgs "" sqm) ;;
	adguard) ka_cfgs=$(ka_mod_cfgs "" adguardhome dhcp) ;;
	passwall) ka_cfgs=$(ka_mod_cfgs "" passwall passwall2) ;;
	phone) ka_cfgs=$(ka_mod_cfgs "" modem-sip) ;;
	tools) ka_cfgs=$(ka_mod_cfgs "" etherwake) ;;
	bandix) ka_cfgs=$(ka_mod_cfgs "" bandix) ;;
	*) ka_cfgs='{}' ;;
	esac
	printf '{"id":"%s","configs":%s,"status":%s}' "$KA_MODULE" "$ka_cfgs" "$(cat "$T/mod.status")"
}

ka_mod_status() {
	case "$KA_MODULE" in
	wireless) ka_m_wifi ;;
	firewall) ka_st_firewall ;;
	services) ka_st_services ;;
	vpn) ka_st_vpn ;;
	packages) ka_st_packages ;;
	backup) ka_st_backup ;;
	reboot) ka_st_reboot ;;
	parental) ka_st_parental ;;
	diagnostics) ka_st_diag ;;
	sqm) ka_st_sqm ;;
	adguard) ka_st_adguard ;;
	logs) ka_st_logs ;;
	storage) ka_st_storage ;;
	system) ka_st_system ;;
	passwall) ka_st_passwall ;;
	phone) ka_st_phone ;;
	tools) ka_st_tools ;;
	bandix) ka_st_bandix ;;
	esac
}

ka_st_firewall() {
	ka_uci_show firewall > "$T/fw.txt"
	A_fw=$(ka_fw)
	export A_fw
	ka_awk '
	BEGIN {
		ucload(ENVIRON["T"] "/fw.txt"); z = ""; r = 0; f = 0
		for (s = 1; s <= UNS; s++) {
			sc = US[s]; ty = UT[sc]
			if (ty == "zone") {
				e = adds("", "name", UO[sc, "name"]); e = adds(e, "input", UO[sc, "input"]); e = adds(e, "output", UO[sc, "output"]); e = adds(e, "forward", UO[sc, "forward"])
				e = addb(e, "masq", UO[sc, "masq"] == "1")
				k = split(UV[sc, "network"], na, "\001"); nl = ""; for (j = 1; j <= k; j++) nl = nl (nl == "" ? "" : ",") str(na[j])
				e = add(e, "network", "[" nl "]")
				z = z (z == "" ? "" : ",") "{" e "}"
			} else if (ty == "rule") r++
			else if (ty == "redirect") f++
		}
		o = add("", "backend", jstr(ENVIRON["A_fw"])); o = add(o, "zones", "[" z "]"); o = add(o, "rules", r); o = add(o, "forwards", f)
		print "{" o "}"
	}'
}

ka_st_services() {
	ka_leases_find
	A_cron="$KA_ROOT/etc/crontabs/root"
	export A_cron
	ka_fetch rc rc list '' services || true
	ka_awk '
	BEGIN {
		loadj(ENVIRON["T"] "/rc.raw", "rc"); n = keys("rc", ks); sv = ""
		for (i = 1; i <= n; i++) { b = "rc/" ks[i] "/"; e = add("", "name", str(ks[i])); e = addb(e, "enabled", V[b "enabled"] == "true"); e = addb(e, "running", V[b "running"] == "true"); sv = sv (sv == "" ? "" : ",") "{" e "}" }
		lease_load(); lc = NLL
		cr = ""; while ((getline l < (ENVIRON["A_cron"])) > 0) cr = cr (cr == "" ? "" : "\n") l
		o = add("", "services", "[" sv "]"); o = add(o, "cron", str(cutline(cr, 8192))); o = add(o, "leases_count", lc + 0)
		print "{" o "}"
	}'
}

ka_st_vpn() {
	wg show all dump 2>/dev/null | tr -d '\000-\010\013-\037\177' > "$T/wg.txt"
	ka_has_bin tailscale && tailscale status --json > "$T/ts.raw" 2>/dev/null
	ka_fetch ovpn service list '{"name":"openvpn"}' vpn || true
	ka_awk '
	BEGIN {
		T = ENVIRON["T"]; loadj(T "/ts.raw", "ts"); loadj(T "/ovpn.raw", "ovpn"); FS = "\t"; pl = ""
		while ((getline l < (T "/wg.txt")) > 0) {
			n = split(l, f, "\t")
			if (n < 8) continue
			e = adds("", "interface", f[1]); e = adds(e, "public_key", f[2]); e = adds(e, "endpoint", f[4] == "(none)" ? "" : f[4])
			e = addn(e, "latest_handshake", f[6]); e = addn(e, "rx", f[7]); e = addn(e, "tx", f[8])
			pl = pl (pl == "" ? "" : ",") "{" e "}"
		}
		o = add("", "wireguard", "[" pl "]")
		t = ""
		if (V["ts/BackendState"] != "") {
			t = adds("", "backend_state", V["ts/BackendState"]); t = addb(t, "online", V["ts/Self/Online"] == "true")
			k = cnt("ts/TailscaleIPs"); il = ""
			for (j = 0; j < k; j++) il = il (il == "" ? "" : ",") str(V["ts/TailscaleIPs/" j])
			t = add(t, "ips", "[" il "]")
		}
		if (t != "") o = add(o, "tailscale", "{" t "}")
		n = keys("ovpn/openvpn/instances", ks); ol = ""
		for (i = 1; i <= n; i++) { e = adds("", "name", ks[i]); e = addb(e, "running", V["ovpn/openvpn/instances/" ks[i] "/running"] == "true"); ol = ol (ol == "" ? "" : ",") "{" e "}" }
		o = add(o, "openvpn", "[" ol "]")
		print "{" o "}"
	}'
}

ka_st_packages() {
	ka_mod_df
	ka_mod_installed > "$T/pk.tsv"
	A_eng=$(ka_pkg)
	export A_eng
	ka_awk '
	BEGIN {
		FS = "\t"
		while ((getline l < (ENVIRON["T"] "/df.txt")) > 0) { n = split(l, f, " "); if (f[n] == "/overlay" && f[4] ~ /^[0-9]+$/) fr = f[4] * 1024 }
		il = ""
		while ((getline l < (ENVIRON["T"] "/pk.tsv")) > 0) { split(l, f, "\t"); e = adds("", "name", f[1]); e = adds(e, "version", f[2]); il = il (il == "" ? "" : ",") "{" e "}" }
		o = add("", "engine", jstr(ENVIRON["A_eng"])); o = addn(o, "free_bytes", fr); o = add(o, "installed", "[" il "]")
		print "{" o "}"
	}'
}

ka_st_backup() {
	ka_mod_df
	ka_board || true
	A_bf=$(sysupgrade -l 2>/dev/null | wc -l | tr -d ' ')
	export A_bf
	ka_awk '
	BEGIN {
		loadj(ENVIRON["T"] "/sysboard.raw", "sysboard")
		while ((getline l < (ENVIRON["T"] "/df.txt")) > 0) { n = split(l, f, " "); if (f[n] == "/overlay" && f[4] ~ /^[0-9]+$/) fr = f[4] * 1024 }
		sysboard(); b = BO; r = RE
		o = add("", "board", "{" b "}"); o = add(o, "release", "{" r "}"); o = add(o, "sysupgrade", "true"); o = addn(o, "backup_files", ENVIRON["A_bf"]); o = addn(o, "flash_free", fr)
		print "{" o "}"
	}'
}

ka_st_reboot() {
	fw_printenv 2>/dev/null | tr -d '\000-\010\013-\037\177' > "$T/env.txt"
	ka_awk '
	BEGIN {
		FS = "="
		while ((getline l < (ENVIRON["T"] "/env.txt")) > 0) { p = index(l, "="); if (p) E[substr(l, 1, p - 1)] = substr(l, p + 1) }
		cur = E["boot_part"]; if (cur == "") cur = E["active_partition"]
		if (cur != "1" && cur != "2") { print "{}"; exit }
		oth = (cur == "1") ? "2" : "1"
		c = add("", "label", str("Partition " cur)); v = E["fw_version_" cur]; if (v != "") c = add(c, "version", str(v))
		d = add("", "label", str("Partition " oth)); v = E["fw_version_" oth]; if (v != "") d = add(d, "version", str(v))
		print "{\"current\":{" c "},\"other\":{" d "}}"
	}'
}

ka_st_parental() {
	ka_uci_show firewall > "$T/fw.txt"
	ka_awk '
	BEGIN {
		ucload(ENVIRON["T"] "/fw.txt"); pl = ""
		for (s = 1; s <= UNS; s++) {
			sc = US[s]
			if (UT[sc] != "rule" || UO[sc, "name"] !~ /^(Pause_Internet_|Parental_|Block_)/) continue
			e = adds("", "name", UO[sc, "name"]); e = adds(e, "src_mac", UO[sc, "src_mac"]); e = adds(e, "dest", UO[sc, "dest"]); e = adds(e, "start_time", UO[sc, "start_time"]); e = adds(e, "stop_time", UO[sc, "stop_time"])
			e = adds(e, "weekdays", UO[sc, "weekdays"]); e = addb(e, "enabled", UO[sc, "enabled"] != "0")
			pl = pl (pl == "" ? "" : ",") "{" e "}"
		}
		print "{\"profiles\":[" pl "]}"
	}'
}

ka_st_diag() {
	ip -4 route show 2>/dev/null | head -n 64 > "$T/r4.txt"
	ip -6 route show 2>/dev/null | head -n 64 > "$T/r6.txt"
	ip neigh show 2>/dev/null | head -n 256 > "$T/nb.txt"
	A_cc=$(head -n 1 "$KA_ROOT/proc/sys/net/netfilter/nf_conntrack_count" 2>/dev/null)
	A_cm=$(head -n 1 "$KA_ROOT/proc/sys/net/netfilter/nf_conntrack_max" 2>/dev/null)
	cat "$KA_ROOT/tmp/resolv.conf.d/resolv.conf.auto" "$KA_ROOT/tmp/resolv.conf.auto" "$KA_ROOT/etc/resolv.conf" 2>/dev/null | sed -n 's/^nameserver[[:space:]]*\([^[:space:]]*\).*/\1/p' | sort -u > "$T/dns.txt"
	export A_cc A_cm
	ka_awk '
	function lines(f,   l, o) { o = ""; while ((getline l < f) > 0) { gsub(/[\001-\010\013-\037\177]/, "", l); o = o (o == "" ? "" : ",") str(l) } close(f); return "[" o "]" }
	BEGIN {
		T = ENVIRON["T"]
		o = add("", "routes", "{\"v4\":" lines(T "/r4.txt") ",\"v6\":" lines(T "/r6.txt") "}")
		o = add(o, "neighbours", lines(T "/nb.txt"))
		c = addn("", "count", ENVIRON["A_cc"]); c = addn(c, "max", ENVIRON["A_cm"]); if (c != "") o = add(o, "conntrack", "{" c "}")
		o = add(o, "dns_servers", lines(T "/dns.txt"))
		print "{" o "}"
	}'
}

ka_st_sqm() {
	ka_uci_show sqm > "$T/sqm.txt"
	tc qdisc show 2>/dev/null > "$T/tc.txt"
	ka_fetch dev network.device status '' sqm || true
	ka_awk '
	BEGIN {
		T = ENVIRON["T"]; loadj(T "/dev.raw", "dev"); ucload(T "/sqm.txt")
		while ((getline l < (T "/tc.txt")) > 0) { n = split(l, f, " "); for (i = 1; i < n; i++) if (f[i] == "dev" && (l ~ /cake|fq_codel|htb/)) RUN[f[i + 1]] = 1 }
		q = ""
		for (s = 1; s <= UNS; s++) {
			sc = US[s]; if (UT[sc] != "queue") continue
			ifn = UO[sc, "interface"]
			e = adds("", "name", substr(sc, 5)); e = adds(e, "interface", ifn); e = addb(e, "running", UO[sc, "enabled"] == "1" && (ifn in RUN))
			q = q (q == "" ? "" : ",") "{" e "}"
		}
		n = keys("dev", ks); il = ""
		for (i = 1; i <= n; i++) if (ks[i] != "lo" && V["dev/" ks[i] "/up"] == "true") il = il (il == "" ? "" : ",") str(ks[i])
		print "{\"running\":[" q "],\"interfaces\":[" il "]}"
	}'
}

ka_st_adguard() {
	ka_uci_show adguardhome > "$T/agh.txt"
	ka_fetch svc service list '{"name":"adguardhome"}' adguard || true
	A_inst=false
	ka_has_bin AdGuardHome && A_inst=true
	A_ver=""
	[ "$A_inst" = true ] && A_ver=$(AdGuardHome --version 2>/dev/null | head -n 1 | sed -n 's/.*version[[:space:]]*v\{0,1\}\([0-9][0-9A-Za-z.+-]*\).*/\1/p')
	A_root=$KA_ROOT
	export A_inst A_ver A_root
	ka_awk '
	BEGIN {
		T = ENVIRON["T"]; loadj(T "/svc.raw", "svc"); ucload(T "/agh.txt")
		cp = UO["adguardhome.@adguardhome[0]", "configpath"]
		if (cp == "") for (s = 1; s <= UNS; s++) if (UT[US[s]] == "adguardhome" && UO[US[s], "configpath"] != "") cp = UO[US[s], "configpath"]
		if (cp == "") cp = "/etc/AdGuardHome.yaml"
		run = 0; n = keys("svc/adguardhome/instances", ks)
		for (i = 1; i <= n; i++) if (V["svc/adguardhome/instances/" ks[i] "/running"] == "true") run = 1
		sec = ""
		while ((getline l < (ENVIRON["A_root"] cp)) > 0) {
			if (l ~ /^[a-z_]+:/) { sec = l; sub(/:.*/, "", sec) }
			if (sec == "http" && l ~ /^[ \t]+address:/) { a = l; sub(/.*:/, "", a); gsub(/[ \t"\047]/, "", a); wp = a }
			if (sec == "dns" && l ~ /^[ \t]+port:/) { a = l; sub(/.*:/, "", a); gsub(/[ \t]/, "", a); dp = a }
			if (sec == "" && l ~ /^bind_port:/) { a = l; sub(/.*:/, "", a); gsub(/[ \t]/, "", a); wp = a }
		}
		o = add("", "installed", ENVIRON["A_inst"]); o = addb(o, "running", run); o = adds(o, "version", ENVIRON["A_ver"]); o = adds(o, "config_path", cp)
		o = addn(o, "web_port", wp); o = addn(o, "dns_port", dp)
		print "{" o "}"
	}'
}

ka_st_logs() {
	if [ "$KA_KIND" = kernel ]; then
		ka_src=dmesg
		dmesg 2>/dev/null
	else
		ka_src=logread
		logread 2>/dev/null
	fi | tr -d '\000-\010\013-\037\177' > "$T/log.raw"
	if [ -n "$KA_GREP" ]; then
		grep -F -- "$KA_GREP" "$T/log.raw" | tail -n "$KA_LINES" > "$T/log.txt"
	else
		tail -n "$KA_LINES" "$T/log.raw" > "$T/log.txt"
	fi
	ka_up
	A_kind=$KA_KIND A_now=$(date +%s) A_up=${KA_UP%%.*}
	export A_kind A_now A_up
	ka_awk '
	function days(y, mo, d,   era, yoe, mp, dy) { y -= (mo <= 2); era = int(y / 400); yoe = y - era * 400; mp = (mo + 9) % 12; dy = int((153 * mp + 2) / 5) + d - 1; return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + dy - 719468 }
	function sysep(t,   q, h, mo) {
		split(t, q, " "); split(q[4], h, ":"); mo = (index("JanFebMarAprMayJunJulAugSepOctNovDec", q[2]) - 1) / 3 + 1
		return days(q[5] + 0, mo, q[3] + 0) * 86400 + h[1] * 3600 + h[2] * 60 + h[3]
	}
	BEGIN { k = ENVIRON["A_kind"]; o = ""; now = ENVIRON["A_now"] + 0; up = ENVIRON["A_up"] + 0 }
	{
		ts = ""; lv = ""; src = ""; tx = $0
		if (k == "kernel") {
			if (match($0, /^\[[ 0-9.]+\] /)) { ts = substr($0, 2, RLENGTH - 4); gsub(/ /, "", ts); tx = substr($0, RLENGTH + 1); ts = int(now - up + ts) }
			src = "kernel"
		} else if (match($0, /^[A-Z][a-z][a-z] [A-Z][a-z][a-z] +[0-9]+ [0-9:]+ [0-9]+ /)) {
			ts = sysep(substr($0, 1, RLENGTH - 1)); tx = substr($0, RLENGTH + 1)
			split(tx, p, " "); fl = p[1]; sub(/^[^.]*\./, "", fl); lv = fl
			sub(/^[^ ]+ +/, "", tx); src = tx; sub(/:.*/, "", src); sub(/\[.*/, "", src); sub(/^[^:]*: ?/, "", tx)
		}
		e = addn("", "ts", ts); e = adds(e, "level", lv); e = adds(e, "source", src); e = add(e, "text", str(tx))
		o = o (o == "" ? "" : ",") "{" e "}"
	}
	END { print "{\"lines\":[" o "]}" }' "$T/log.txt"
}

ka_st_storage() {
	ka_mod_df
	block info 2>/dev/null | tr -d '\000-\010\013-\037\177' > "$T/blk.txt"
	ka_awk '
	BEGIN {
		ml = ""
		while ((getline l < (ENVIRON["T"] "/df.txt")) > 0) {
			n = split(l, f, " "); if (n < 6 || f[2] !~ /^[0-9]+$/) continue
			e = adds("", "device", f[1]); e = adds(e, "mount", f[n]); e = add(e, "total", f[2] * 1024); e = add(e, "used", f[3] * 1024)
			ml = ml (ml == "" ? "" : ",") "{" e "}"
		}
		bl = ""
		while ((getline l < (ENVIRON["T"] "/blk.txt")) > 0) {
			d = l; sub(/:.*/, "", d); e = adds("", "device", d)
			if (match(l, /LABEL="[^"]*"/)) e = adds(e, "label", substr(l, RSTART + 7, RLENGTH - 8))
			if (match(l, /UUID="[^"]*"/)) e = adds(e, "uuid", substr(l, RSTART + 6, RLENGTH - 7))
			if (match(l, /TYPE="[^"]*"/)) e = adds(e, "fs", substr(l, RSTART + 6, RLENGTH - 7))
			bl = bl (bl == "" ? "" : ",") "{" e "}"
		}
		print "{\"mounts\":[" ml "],\"devices\":[" bl "]}"
	}'
}

ka_st_system() {
	ka_m_router > "$T/sys.router"
	top -b -n 1 2>/dev/null | tr -d '\000-\010\013-\037\177' | awk '/PID +PPID/ { f = 1; next } f && $1 ~ /^[0-9]+$/ { print $1 "\t" $(NF - 1) "\t" $NF }' | sort -t'	' -k2 -nr | head -n 15 > "$T/top.tsv"
	ka_pids=$(cut -f1 "$T/top.tsv" | sed "s|^|$KA_ROOT/proc/|; s|\$|/status|" | tr '\n' ' ')
	[ -n "$ka_pids" ] && awk '/^VmRSS:/ { split(FILENAME, p, "/"); print p[length(p) - 1] "\t" $2 * 1024 }' $ka_pids 2>/dev/null > "$T/rss.tsv"
	: >> "$T/rss.tsv"
	ka_awk '
	BEGIN {
		FS = "\t"
		while ((getline l < (ENVIRON["T"] "/rss.tsv")) > 0) { split(l, f, "\t"); R[f[1]] = f[2] }
		pl = ""
		while ((getline l < (ENVIRON["T"] "/top.tsv")) > 0) {
			split(l, f, "\t"); c = f[2]; sub(/%/, "", c)
			e = add("", "pid", f[1] + 0); e = adds(e, "name", f[3]); e = addn(e, "cpu_pct", c); e = addn(e, "rss", R[f[1]])
			pl = pl (pl == "" ? "" : ",") "{" e "}"
		}
		getline r < (ENVIRON["T"] "/sys.router"); sub(/}$/, "", r)
		print r ",\"processes\":[" pl "]}"
	}'
}

ka_st_passwall() {
	ka_pw=passwall
	[ -s "$KA_ROOT/etc/config/passwall" ] || ka_pw=passwall2
	ka_uci_show "$ka_pw" > "$T/pw.txt"
	A_pw=$ka_pw A_run=false
	ps 2>/dev/null | grep -v grep | grep -q "$ka_pw" && A_run=true
	export A_pw A_run
	ka_awk '
	BEGIN {
		ucload(ENVIRON["T"] "/pw.txt"); pw = ENVIRON["A_pw"]
		nd = UO[pw ".@global[0]", "tcp_node"]
		if (nd == "") for (s = 1; s <= UNS; s++) if (UT[US[s]] == "global" && UO[US[s], "tcp_node"] != "") nd = UO[US[s], "tcp_node"]
		o = add("", "running", ENVIRON["A_run"]); o = adds(o, "node", nd); o = add(o, "kind", jstr(pw))
		print "{" o "}"
	}'
}

ka_st_phone() {
	ka_o=""
	for ka_x in fxs modem-sip; do
		ka_has_obj "$ka_x" || continue
		ka_k=$(printf '%s' "$ka_x" | tr '-' '_')
		if ka_fetch "ph_$ka_k" "$ka_x" status '' phone; then
			ka_o="$ka_o${ka_o:+,}\"$ka_k\":$(tr -d '\n\t' < "$T/ph_$ka_k.raw")"
		fi
	done
	printf '{%s}' "$ka_o"
}

ka_st_tools() {
	ka_leases_find
	ka_awk '
	BEGIN {
		FS = " "; hl = ""
		lease_load()
		for (q = 1; q <= NLL && q <= 50; q++) {
			split(LL[q], f, " "); m = mac(f[2]); if (m == "") continue
			e = add("", "mac", jstr(m)); e = adds(e, "ip", f[3]); if (f[4] != "*") e = adds(e, "name", f[4])
			hl = hl (hl == "" ? "" : ",") "{" e "}"
		}
		print "{\"wol\":true,\"hosts\":[" hl "]}"
	}'
}

ka_st_bandix() {
	ka_has_obj luci.bandix && A_run=true || A_run=false
	A_ver=$(ka_mod_installed | awk -F'\t' '$1 ~ /bandix/ { print $2; exit }')
	export A_run A_ver
	ka_awk 'BEGIN { o = add("", "running", ENVIRON["A_run"]); o = adds(o, "version", ENVIRON["A_ver"]); print "{" o "}" }'
}
