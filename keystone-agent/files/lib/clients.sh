#!/bin/sh

ka_sta_cli() {
	iwinfo "$1" assoclist 2>/dev/null | tr -d '\000-\010\013-\037\177' | awk -v ifn="$1" '
	/^[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f:]+ / { m = tolower($1); sig = $2; noise = $5; rx = ""; tx = "" }
	/RX:/ { rx = $2 * 1000 }
	/TX:/ { tx = $2 * 1000; if (m != "") print m "\t" ifn "\t" sig "\t" noise "\t" rx "\t" tx "\t\t\t"; m = "" }'
}

ka_leases_find() {
	KA_LEASES=""
	for ka_f in /tmp/dhcp.leases /var/dhcp.leases /tmp/dnsmasq.leases /var/lib/misc/dnsmasq.leases; do
		[ -f "$KA_ROOT$ka_f" ] && KA_LEASES="$KA_LEASES${KA_LEASES:+$KA_NL}$KA_ROOT$ka_f"
	done
	A_leases=$KA_LEASES
	export A_leases
}

ka_sta_prepare() {
	[ -f "$T/sta.done" ] && return 0
	: > "$T/sta.done"
	: > "$T/ifaces.tsv"
	: > "$T/sta.tsv"
	: > "$T/stalist"
	ka_uci_show wireless > "$T/uci_wl.txt"
	ka_fetch wstat network.wireless status '' devices || return 0
	ka_awk '
	BEGIN {
		loadj(ENVIRON["T"] "/wstat.raw", "wstat"); n = keys("wstat", rk)
		for (i = 1; i <= n; i++) {
			r = "wstat/" rk[i] "/"; m = cnt(r "interfaces")
			for (j = 0; j < m; j++) {
				b = r "interfaces/" j "/"
				if (V[b "ifname"] != "") print V[b "ifname"] "\001" V[b "config/ssid"] "\001" V[r "config/band"] "\001" rk[i]
			}
		}
	}' > "$T/ifaces.tsv"
	ka_i=0
	while IFS=$KA_SEP read -r ka_if ka_ss ka_bd ka_rd <&3; do
		ka_i=$((ka_i + 1))
		ka_got=0
		if ka_has_obj "hostapd.$ka_if" && ka_fetch "ha$ka_i" "hostapd.$ka_if" get_clients '' devices; then
			printf 'h %s %s\n' "$ka_i" "$ka_if" >> "$T/stalist"
			ka_got=1
		fi
		ka_iw=1
		[ "$1" = lite ] && [ $ka_got -eq 1 ] && ka_iw=0
		if [ $ka_iw -eq 1 ] && ka_has_obj iwinfo && ka_fetch "iw$ka_i" iwinfo assoclist "{\"device\":\"$ka_if\"}" devices; then
			printf 'w %s %s\n' "$ka_i" "$ka_if" >> "$T/stalist"
			ka_got=1
		fi
		if [ $ka_got -eq 0 ] && ka_has_bin iwinfo; then
			ka_sta_cli "$ka_if" >> "$T/sta.tsv"
		fi
	done 3< "$T/ifaces.tsv"
	[ -s "$T/stalist" ] || return 0
	ka_awk '
	BEGIN {
		T = ENVIRON["T"]
		while ((getline l < (T "/stalist")) > 0) {
			split(l, f, " "); i = f[2]; ifn = f[3]
			if (f[1] == "h") {
				p = "ha" i; loadj(T "/" p ".raw", p); n = keys(p "/clients", ks)
				for (j = 1; j <= n; j++) { b = p "/clients/" ks[j] "/"; print mac(ks[j]) "\t" ifn "\t" V[b "signal"] "\t\t\t\t\t" V[b "bytes/tx"] "\t" V[b "bytes/rx"] }
			} else {
				p = "iw" i; loadj(T "/" p ".raw", p); n = cnt(p "/results")
				for (j = 0; j < n; j++) { b = p "/results/" j "/"; print mac(V[b "mac"]) "\t" ifn "\t" V[b "signal"] "\t" V[b "noise"] "\t" V[b "rx/rate"] "\t" V[b "tx/rate"] "\t" V[b "connected_time"] "\t" V[b "tx/bytes"] "\t" V[b "rx/bytes"] }
			}
		}
	}' >> "$T/sta.tsv"
}

ka_dev_prepare() {
	[ -f "$T/dev.prepared" ] && return 0
	: > "$T/dev.prepared"
	ka_leases_find
	if ka_has_obj luci-rpc; then
		[ -n "$KA_LEASES" ] || ka_fetch lrpc luci-rpc getDHCPLeases '' devices || true
		ka_fetch hints luci-rpc getHostHints '' devices || true
	fi
	ip neigh show > "$T/neigh.txt" 2>/dev/null
	A_nk=ip A_neigh=$T/neigh.txt
	[ -s "$T/neigh.txt" ] || A_nk=arp A_neigh=$KA_ROOT/proc/net/arp
	A_ethers=$KA_ROOT/etc/ethers
	cat "$KA_ROOT"/sys/class/net/*/address > "$T/self.txt" 2>/dev/null
	export A_nk A_neigh A_ethers
	if ka_has_obj luci.bandix; then
		ka_fetch bandix luci.bandix getStatus '' rates || true
	fi
	ka_sta_prepare "$1"
	ka_uci_show dhcp > "$T/uci_dhcp.txt"
	[ "$1" = lite ] || ka_uci_show firewall > "$T/uci_fw.txt"
}

KA_DEVB='
function touch(m) { if (!(m in K)) { K[m] = 1; ORD[++N] = m } }
function addv6(m, a) { if (a != "" && !((m, a) in V6S)) { V6S[m, a] = 1; V6[m] = V6[m] (V6[m] == "" ? "" : "\001") a } }
function shortn(s) { sub(/\..*$/, "", s); return s }
function bandof(b) { return (b == "2g" || b == "5g" || b == "6g") ? b : "" }
function devname(m,   nm) {
	nm = SN[m]; if (nm == "") nm = LN[m]; if (nm == "") nm = HN[m]; if (nm == "") nm = EN[m]; if (nm == "") nm = shortn(BH[m])
	return nm
}
function dev(m,   o, ip, nm, c, s, x, bz, wf) {
	ip = LIP[m]; if (ip == "") ip = NIP[m]; if (ip == "") ip = BIP4[m]; if (ip == "") ip = HIP[m]
	nm = devname(m)
	c = "unknown"
	wf = (m in SIF) || BCONN[m] == "wifi"
	if (wf) c = "wifi"
	else if (BCONN[m] == "wired" || BCONN[m] == "lan" || BCONN[m] == "router" || ONL[m]) c = "wired"
	o = add("", "mac", jstr(m))
	o = adds(o, "ipv4", ip)
	o = add(o, "ipv6", jlist(V6[m], "\001"))
	o = adds(o, "name", nm); o = adds(o, "hostname", LN[m])
	o = addb(o, "online", ONL[m])
	o = add(o, "conn", jstr(c))
	if (c == "wifi") {
		x = SIF[m]; if (x == "") x = BUP[m]
		o = adds(o, "ssid", ISS[x]); o = adds(o, "iface", x); o = addj(o, "band", bandof(IBD[x]))
		o = addn(o, "signal", SSG[m]); o = addn(o, "noise", SNO[m]); o = addn(o, "rx_rate", SRX[m]); o = addn(o, "tx_rate", STX[m]); o = addn(o, "connected", SCT[m])
	}
	if (BRB[m] != "" || BTB[m] != "") { bz = add("", "rx", BRB[m] + 0); bz = add(bz, "tx", BTB[m] + 0); o = add(o, "bytes", "{" bz "}") }
	else if (SBR[m] != "" || SBT[m] != "") { bz = add("", "rx", SBR[m] + 0); bz = add(bz, "tx", SBT[m] + 0); o = add(o, "bytes", "{" bz "}") }
	if (m in BKN) { bz = add("", "down", BRR[m] + 0); bz = add(bz, "up", BTR[m] + 0); o = add(o, "rates", "{" bz "}") }
	s = ""
	if (LE[m] + 0 > 0) s = add(s, "expires", LE[m] + 0)
	if (m in HASN) { s = add(s, "static", "true"); s = adds(s, "static_name", SN[m]) }
	if (s != "") o = add(o, "lease", "{" s "}")
	o = addb(o, "paused", m in PAUSED)
	o = addb(o, "banned", m in BANNED)
	if (!ONL[m] && isnum(BLAST[m]) && BLAST[m] > 0) o = add(o, "last_seen", int(BLAST[m] / 1000))
	return o
}
BEGIN {
	T = ENVIRON["T"]; mode = ENVIRON["A_mode"]; want = ENVIRON["A_mac"]; offl = ENVIRON["A_offline"]
	loadj(T "/bandix.raw", "bandix"); loadj(T "/hints.raw", "hints"); loadj(T "/lrpc.raw", "lrpc")
	ucload(T "/uci_dhcp.txt")
	if (mode != "count") { ucload(T "/uci_fw.txt"); ucload(T "/uci_wl.txt") }
	apmode = (UO["dhcp.lan", "ignore"] == "1")
	for (s = 1; s <= UNS; s++) {
		sc = US[s]
		if (UT[sc] == "host") {
			ml = UV[sc, "mac"]; gsub(/\001/, " ", ml); n = split(ml, ma, " ")
			for (i = 1; i <= n; i++) { m = mac(ma[i]); if (m == "") continue; touch(m); SN[m] = UO[sc, "name"]; HASN[m] = 1; if (UO[sc, "ip"] != "") LIP[m] = UO[sc, "ip"] }
		} else if (UT[sc] == "rule" && UO[sc, "enabled"] != "0" && (UO[sc, "name"] ~ /^Pause_Internet_/ || toupper(UO[sc, "target"]) ~ /^(DROP|REJECT|STOP)$/)) {
			n = split(UV[sc, "src_mac"], ma, "\001")
			for (i = 1; i <= n; i++) { m = mac(ma[i]); if (m != "") PAUSED[m] = 1 }
		} else if (UT[sc] == "wifi-iface" && UO[sc, "macfilter"] == "deny") {
			n = split(UV[sc, "maclist"], ma, "\001")
			for (i = 1; i <= n; i++) { m = mac(ma[i]); if (m != "") BANNED[m] = 1 }
		}
	}
	lease_load()
	for (q = 1; q <= NLL; q++) {
		split(LL[q], f, " "); m = mac(f[2]); if (m == "") continue
		touch(m); LE[m] = f[1]; if (f[3] != "") LIP[m] = f[3]; if (f[4] != "*" && f[4] != "") LN[m] = f[4]
	}
	n = cnt("lrpc/dhcp_leases")
	for (i = 0; i < n; i++) {
		b = "lrpc/dhcp_leases/" i "/"; m = mac(V[b "macaddr"]); if (m == "") continue
		touch(m); if (V[b "ipaddr"] != "") LIP[m] = V[b "ipaddr"]; if (V[b "hostname"] != "") LN[m] = V[b "hostname"]
	}
	n = keys("hints", hk)
	for (i = 1; i <= n; i++) {
		m = mac(hk[i]); if (m == "") continue
		touch(m); b = "hints/" hk[i] "/"
		HN[m] = shortn(V[b "name"]); HIP[m] = V[b "ipaddrs/0"]
		for (j = 0; j < cnt(b "ip6addrs"); j++) addv6(m, V[b "ip6addrs/" j])
	}
	while ((getline l < ENVIRON["A_ethers"]) > 0) { split(l, f, " "); m = mac(f[1]); if (m == "") continue; touch(m); EN[m] = f[2] }
	FS = "\t"
	nk = ENVIRON["A_nk"]; ln = 0
	while ((getline l < ENVIRON["A_neigh"]) > 0) {
		n = split(l, g, " "); f[1] = g[1]; f[2] = ""; f[3] = g[n]
		if (nk == "arp") { if (++ln == 1 || g[3] != "0x2") continue; f[2] = g[4]; f[3] = "COMPLETE" }
		else for (j = 1; j < n; j++) if (g[j] == "lladdr") f[2] = g[j + 1]
		m = mac(f[2]); if (m == "" || m == "00:00:00:00:00:00") continue
		touch(m)
		if (f[1] ~ /:/) addv6(m, f[1]); else if (NIP[m] == "") NIP[m] = f[1]
		if (f[3] ~ /^(REACHABLE|DELAY|PROBE|COMPLETE)$/) ONL[m] = 1
	}
	while ((getline l < (T "/ifaces.tsv")) > 0) { split(l, f, "\001"); ISS[f[1]] = f[2]; IBD[f[1]] = f[3] }
	while ((getline l < (T "/sta.tsv")) > 0) {
		split(l, f, "\t"); m = mac(f[1]); if (m == "") continue
		touch(m); SIF[m] = f[2]; ONL[m] = 1
		if (f[3] != "") SSG[m] = f[3]; if (f[4] != "") SNO[m] = f[4]; if (f[5] != "") SRX[m] = f[5]; if (f[6] != "") STX[m] = f[6]
		if (f[7] != "") SCT[m] = f[7]; if (f[8] != "") SBR[m] = f[8]; if (f[9] != "") SBT[m] = f[9]
	}
	while ((getline l < (T "/self.txt")) > 0) { m = mac(l); if (m != "") SELF[m] = 1 }
	n = cnt("bandix/d")
	for (i = 0; i < n; i++) {
		b = "bandix/d/" i "/"; m = mac(V[b "mac"]); if (m == "") continue
		if (V[b "conn"] == "router") { SELF[m] = 1; continue }
		touch(m); BKN[m] = 1
		BIP4[m] = V[b "ip4"]; BH[m] = V[b "host"]; BCONN[m] = V[b "conn"]; BUP[m] = V[b "uplink"]
		BRB[m] = V[b "t_rx_b"]; BTB[m] = V[b "t_tx_b"]; BRR[m] = V[b "t_rx_r"]; BTR[m] = V[b "t_tx_r"]; BLAST[m] = V[b "last"]
		for (j = 0; j < cnt(b "ip6"); j++) addv6(m, V[b "ip6/" j])
		if (BRR[m] + BTR[m] > 0) ONL[m] = 1
	}
	if (mode == "count") {
		on = 0; kn = 0; for (i = 1; i <= N; i++) if (!(ORD[i] in SELF)) { kn++; if (ONL[ORD[i]]) on++ }
		print "{\"online\":" on ",\"known\":" kn "}"
		exit
	}
	if (mode == "one") {
		if ((want in K) && !(want in SELF)) print "{" dev(want) "}"
		exit
	}
	for (i = 1; i <= N; i++) {
		m = ORD[i]
		if (m in SELF || (offl == "false" && !ONL[m])) continue
		kk = (ONL[m] ? "0" : "1") tolower(devname(m)) "\001" m
		M++; SK[M] = kk; SM[M] = m
	}
	for (i = 2; i <= M; i++) {
		k = SK[i]; mm = SM[i]; j = i - 1
		while (j >= 1 && SK[j] > k) { SK[j + 1] = SK[j]; SM[j + 1] = SM[j]; j-- }
		SK[j + 1] = k; SM[j + 1] = mm
	}
	if (M > 512) M = 512
	o = ""
	for (i = 1; i <= M; i++) o = o (o == "" ? "" : ",") "{" dev(SM[i]) "}"
	r = add("", "devices", "[" o "]")
	r = addb(r, "ap_mode", apmode)
	print "{" r "}"
}
'

ka_dev_build() {
	A_mode=$1 A_mac=$2 A_offline=$3
	export A_mode A_mac A_offline
	ka_awk "$KA_DEVB"
}

ka_check_devices() {
	KA_OFFL=true
	if ka_param offline; then
		case "$KA_PV" in
		true|false) KA_OFFL=$KA_PV ;;
		*) ka_fail bad_param "offline must be true or false" ;;
		esac
	fi
}

ka_m_devices() {
	ka_dev_prepare
	ka_dev_build list "" "$KA_OFFL"
}

ka_check_device() {
	ka_param mac || ka_fail bad_param "mac is required"
	ka_is_mac "$KA_PV" || ka_fail bad_param "mac must look like aa:bb:cc:dd:ee:ff"
	KA_MAC=$(printf '%s' "$KA_PV" | tr 'A-F' 'a-f')
}

ka_m_device() {
	ka_dev_prepare
	ka_dev_build one "$KA_MAC" true > "$T/one.json"
	[ -s "$T/one.json" ] || ka_fail not_found "device not found"
	read -r ka_d < "$T/one.json"
	A_mac=$KA_MAC
	export A_mac
	ka_usage > "$T/usage.json"
	ka_u=""
	read -r ka_u < "$T/usage.json"
	printf '%s,"vendor_oui":"%s"' "${ka_d%\}}" "${KA_MAC%"${KA_MAC#????????}"}"
	[ -n "$ka_u" ] && printf ',"usage":%s' "$ka_u"
	printf '}
'
}

ka_usage() {
	ka_has_obj keystone.devices || return 0
	ka_fetch usage keystone.devices usage "{\"mac\":\"$KA_MAC\"}" usage || return 0
	ka_awk '
	BEGIN {
		loadj(ENVIRON["T"] "/usage.raw", "usage"); m = ENVIRON["A_mac"]
		n = cnt("usage/devices"); ps = V["usage/period_start"]; dn = ""; up = ""; found = 0
		for (i = 0; i < n; i++) if (mac(V["usage/devices/" i "/mac"]) == m) { b = "usage/devices/" i "/"; dn = V[b "down"]; up = V[b "up"]; found = 1; db = b }
		if (!found) exit
		o = adds("", "period_start", ps); o = addn(o, "down", dn); o = addn(o, "up", up)
		dl = ""; k = cnt(db "days")
		for (j = 0; j < k; j++) { b = db "days/" j "/"; e = adds("", "date", V[b "date"]); e = addn(e, "down", V[b "down"]); e = addn(e, "up", V[b "up"]); dl = dl (dl == "" ? "" : ",") "{" e "}" }
		if (dl != "") o = add(o, "days", "[" dl "]")
		print "{" o "}"
	}'
}
