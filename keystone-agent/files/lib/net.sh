#!/bin/sh

KA_WAN='
function isvpn(p, d) { return p ~ /^(wireguard|openvpn|vpnc|l2tp|pptp)/ || d ~ /^(tun|wg|tailscale)/ }
function ismob(p, d) { return p ~ /^(qmi|mbim|ncm|modemmanager|3g|wwan|quectel)/ || d ~ /^(wwan|rmnet|qmimux|mhi_net|usb[0-9])/ }
function wanpick(   n, i, b, p, d, m, df, k, kn) {
	n = cnt("dump/interface"); m = -1; df = -1
	for (i = 0; i < n; i++) {
		b = "dump/interface/" i "/"
		if (V[b "up"] != "true") continue
		p = V[b "proto"]; d = V[b "l3_device"]
		if (d == "" || isvpn(p, d)) continue
		if (ismob(p, d)) { if (m < 0) m = i; continue }
		kn = cnt(b "route")
		for (k = 0; k < kn; k++) if (V[b "route/" k "/target"] == "0.0.0.0" && V[b "route/" k "/mask"] == "0") { if (df < 0) df = i; break }
	}
	return m >= 0 ? m : df
}
function gw(b,   k, kn) {
	kn = cnt(b "route")
	for (k = 0; k < kn; k++) if (V[b "route/" k "/target"] == "0.0.0.0" && V[b "route/" k "/mask"] == "0") return V[b "route/" k "/nexthop"]
	for (k = 0; k < kn; k++) if (V[b "route/" k "/target"] == "::" && V[b "route/" k "/mask"] == "0") return V[b "route/" k "/nexthop"]
	return ""
}
function dnslist(b,   k, kn, o) {
	kn = cnt(b "dns-server"); o = ""
	for (k = 0; k < kn; k++) if (V[b "dns-server/" k] != "") o = o (o == "" ? "" : ",") str(V[b "dns-server/" k])
	return "[" o "]"
}
'

ka_m_network() {
	ka_fetch dump network.interface dump '' network || { printf '{"interfaces":[]}'; return; }
	ka_fetch dev network.device status '' network || true
	ka_awk "$KA_WAN"'
	BEGIN {
		T = ENVIRON["T"]
		loadj(T "/dump.raw", "dump"); loadj(T "/dev.raw", "dev")
		w = wanpick(); n = cnt("dump/interface"); o = ""
		for (i = 0; i < n; i++) {
			b = "dump/interface/" i "/"
			name = V[b "interface"]; p = V[b "proto"]; d = V[b "l3_device"]; dd = d != "" ? d : V[b "device"]
			e = adds("", "name", name); e = adds(e, "proto", p); e = addb(e, "up", V[b "up"] == "true"); e = adds(e, "device", dd)
			l = ""; k = cnt(b "ipv4-address")
			for (j = 0; j < k; j++) l = l (l == "" ? "" : ",") str(V[b "ipv4-address/" j "/address"] "/" V[b "ipv4-address/" j "/mask"])
			e = add(e, "ipv4", "[" l "]")
			l = ""; k = cnt(b "ipv6-address")
			for (j = 0; j < k; j++) l = l (l == "" ? "" : ",") str(V[b "ipv6-address/" j "/address"] "/" V[b "ipv6-address/" j "/mask"])
			e = add(e, "ipv6", "[" l "]")
			e = adds(e, "gateway", gw(b)); e = add(e, "dns", dnslist(b))
			e = addn(e, "uptime", V[b "uptime"])
			if (d != "") { e = addn(e, "rx", V["dev/" d "/statistics/rx_bytes"]); e = addn(e, "tx", V["dev/" d "/statistics/tx_bytes"]) }
			e = addb(e, "wan", i == w)
			if (ismob(p, dd) && p != "none") kd = "mobile"
			else if (isvpn(p, dd)) kd = "vpn"
			else if (name == "lan" || dd ~ /^br-lan/) kd = "lan"
			else if (i == w || name ~ /^wan/) kd = "wan"
			else kd = "other"
			e = add(e, "kind", jstr(kd))
			pl = ""; pn = cnt("dev/" d "/bridge-members")
			for (j = 0; j < pn; j++) {
				m = V["dev/" d "/bridge-members/" j]
				x = add("", "name", str(m)); x = addb(x, "up", V["dev/" m "/up"] == "true")
				sp = V["dev/" m "/speed"]
				if (match(sp, /^[0-9]+/)) { x = add(x, "speed", substr(sp, 1, RLENGTH)); if (sp ~ /F$/) x = add(x, "duplex", jstr("full")); else if (sp ~ /H$/) x = add(x, "duplex", jstr("half")) }
				pl = pl (pl == "" ? "" : ",") "{" x "}"
			}
			if (pl != "") e = add(e, "ports", "[" pl "]")
			o = o (o == "" ? "" : ",") "{" e "}"
		}
		print "{\"interfaces\":[" o "]}"
	}'
}

ka_home_core() {
	ka_fetch dump network.interface dump '' internet || true
	ka_fetch dev network.device status '' internet || true
	ka_sysinfo || true
	ka_fetch wstat network.wireless status '' wifi || true
	A_rates="" A_plan=""
	if ka_has_obj luci.bandix && ka_fetch bandix luci.bandix getStatus '' rates; then A_rates=1; fi
	if ka_has_obj keystone.history && ka_fetch hist keystone.history info '' plan; then A_plan=1; fi
	export A_rates A_plan
	ka_awk "$KA_WAN"'
	BEGIN {
		T = ENVIRON["T"]
		loadj(T "/dump.raw", "dump"); loadj(T "/dev.raw", "dev"); loadj(T "/sysinfo.raw", "sysinfo"); loadj(T "/wstat.raw", "wstat"); loadj(T "/bandix.raw", "bandix"); loadj(T "/hist.raw", "hist")
		w = wanpick()
		if (w < 0) { it = "{\"up\":false}"; d = "" }
		else {
			b = "dump/interface/" w "/"; d = V[b "l3_device"]
			it = addb("", "up", 1); it = adds(it, "iface", V[b "interface"]); it = adds(it, "device", d); it = adds(it, "proto", V[b "proto"])
			it = adds(it, "ipv4", V[b "ipv4-address/0/address"])
			k = cnt(b "ipv6-address")
			for (j = 0; j < k; j++) { a6 = V[b "ipv6-address/" j "/address"]; if (a6 != "" && a6 !~ /^[fF][eE]80/) { it = adds(it, "ipv6", a6); break } }
			it = adds(it, "gateway", gw(b)); it = add(it, "dns", dnslist(b)); it = addn(it, "uptime", V[b "uptime"])
			it = "{" it "}"
		}
		o = add("", "internet", it)
		rx = V["dev/" d "/statistics/rx_bytes"]; tx = V["dev/" d "/statistics/tx_bytes"]
		x = add("", "rx", isnum(rx) ? rx : 0); x = add(x, "tx", isnum(tx) ? tx : 0)
		o = add(o, "wan_bytes", "{" x "}")
		s = ""
		if (isnum(V["sysinfo/uptime"])) s = add(s, "uptime", V["sysinfo/uptime"])
		if (isnum(V["sysinfo/load/0"])) s = add(s, "load", sprintf("%.2f", V["sysinfo/load/0"] / 65536))
		memcalc()
		if (MT > 0) s = add(s, "mem_used_pct", sprintf("%.1f", 100 * (MT - MA) / MT))
		o = add(o, "system", "{" s "}")
		nr = keys("wstat", rk); up = 0; hs = ""
		for (i = 1; i <= nr; i++) {
			r = "wstat/" rk[i] "/"
			if (V[r "up"] == "true") up++
			if (V[r "disabled"] == "true" || hs != "") continue
			ni = cnt(r "interfaces")
			for (j = 0; j < ni; j++) {
				c = r "interfaces/" j "/config/"
				if (V[c "disabled"] == "true" || V[c "ssid"] == "" || (V[c "mode"] != "" && V[c "mode"] != "ap")) continue
				if (V[c "isolate"] == "true" || V[c "isolate"] == "1") continue
				nn = cnt(c "network"); g = 0
				for (q = 0; q < nn; q++) if (V[c "network/" q] != "lan") g = 1
				if (g) continue
				hs = V[c "ssid"]; break
			}
		}
		wf = add("", "radios_up", up); wf = add(wf, "radios", nr)
		if (hs != "") wf = add(wf, "home_ssid", str(hs))
		o = add(o, "wifi", "{" wf "}")
		if (ENVIRON["A_rates"] != "") {
			n = cnt("bandix/d"); dn = 0; upn = 0
			for (i = 0; i < n; i++) {
				b = "bandix/d/" i "/"
				if (V[b "conn"] == "router") continue
				d = V[b "t_rx_r"] + 0; u = V[b "t_tx_r"] + 0
				dn += d; upn += u
				m = mac(V[b "mac"]); if (m == "" || d + u <= 0) continue
				TS[++tn] = d + u; TM[tn] = m; TD[tn] = d; TU[tn] = u; TN[tn] = V[b "host"]
			}
			r = add("", "down", dn); r = add(r, "up", upn)
			o = add(o, "rates", "{" r "}")
			nt = topn(TS, tn, 5, TO)
			for (k = 1; k <= nt; k++) {
				best = TO[k]
				nm = TN[best]; sub(/\..*$/, "", nm)
				e = add("", "mac", jstr(TM[best])); e = adds(e, "name", nm); e = add(e, "down", TD[best]); e = add(e, "up", TU[best])
				tl = tl (tl == "" ? "" : ",") "{" e "}"
			}
			if (tl != "") o = add(o, "top", "[" tl "]")
		}
		if (ENVIRON["A_plan"] != "") {
			a = V["hist/active_sim"]; n = cnt("hist/plans")
			for (i = 0; i < n; i++) {
				b = "hist/plans/" i "/"
				if (a != "" && V[b "sim"] != a) continue
				p = V[b "plan"]
				if (p != "unlimited" && p != "capped" && p != "fairuse") continue
				pl = adds("", "sim", V[b "sim"]); pl = addj(pl, "plan", p); pl = addn(pl, "allowance_gb", V[b "allowance_gb"]); pl = addn(pl, "billing_day", V[b "billing_day"])
				pl = adds(pl, "period_start", V[b "period_start"]); pl = adds(pl, "period_end", V[b "period_end"]); pl = addn(pl, "down", V[b "down"]); pl = addn(pl, "up", V[b "up"])
				o = add(o, "plan", "{" pl "}")
				break
			}
		}
		print o
	}'
}

ka_m_home() {
	ka_dev_prepare lite
	printf '{'
	ka_home_core
	ka_modem_source
	if [ "$KA_MSRC" != none ] && ka_modem_load ""; then
		printf ',"modem":'
		ka_modem_build summary false
	else
		ka_err modem missing
	fi
	printf ',"devices":'
	ka_dev_build count
	printf '}'
}
