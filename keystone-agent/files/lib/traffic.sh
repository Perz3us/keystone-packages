#!/bin/sh

ka_check_traffic() {
	KA_PERIOD=live
	if ka_param period; then
		case "$KA_PV" in
		live|today|month|billing) KA_PERIOD=$KA_PV ;;
		*) ka_fail bad_param "period must be live, today, month or billing" ;;
		esac
	fi
}

ka_m_traffic() {
	ka_leases_find
	ka_src=""
	ka_has_obj luci.bandix && ka_src="$ka_src bandix"
	ka_has_obj keystone.devices && ka_src="$ka_src keystone.devices"
	ka_has_bin nlbw && ka_src="$ka_src nlbwmon"
	[ "$KA_PERIOD" = today ] && ka_fail unsupported "no source has per-day totals"
	if [ "$KA_PERIOD" != live ]; then
		case "$ka_src" in *keystone.devices*) ka_fetch usage keystone.devices usage '' traffic || true ;; esac
		ka_has_obj keystone.history && { ka_fetch hist keystone.history info '' traffic || true; }
		case "$ka_src" in
		*nlbwmon*) if [ ! -s "$T/usage.raw" ] || [ "$KA_PERIOD" = month ]; then nlbw -c json -g mac > "$T/nlbw.raw" 2>/dev/null; fi ;;
		esac
	fi
	case "$ka_src" in *bandix*) ka_fetch bandix luci.bandix getStatus '' traffic || true ;; esac
	ka_fetch dump network.interface dump '' traffic || true
	ka_fetch dev network.device status '' traffic || true
	A_src=$ka_src A_period=$KA_PERIOD
	export A_src A_period
	ka_awk "$KA_WAN"'
	BEGIN {
		T = ENVIRON["T"]; per = ENVIRON["A_period"]
		loadj(T "/usage.raw", "usage"); loadj(T "/hist.raw", "hist"); loadj(T "/bandix.raw", "bandix"); loadj(T "/dump.raw", "dump"); loadj(T "/dev.raw", "dev"); loadj(T "/nlbw.raw", "nlbw")
		lease_load()
		for (q = 1; q <= NLL; q++) { split(LL[q], f, " "); m = mac(f[2]); if (m != "" && f[4] != "*") LN[m] = f[4] }
		has_usage = ("usage/devices/#" in V); has_nlbw = ("nlbw/data/#" in V)
		src = "bandix"
		if (per != "live") {
			if (has_usage && !(per == "month" && V["usage/period_start"] !~ /-01$/)) src = "usage"
			else if (has_nlbw) src = "nlbw"
			else { print "unsupported"; exit }
		}
		sl = ""; n = split(ENVIRON["A_src"], sa, " ")
		for (i = 1; i <= n; i++) sl = sl (sl == "" ? "" : ",") jstr(sa[i])
		o = add("", "sources", "[" sl "]")
		w = wanpick(); d = w >= 0 ? V["dump/interface/" w "/l3_device"] : ""
		wn = ""
		if (d != "") { wn = addn("", "rx", V["dev/" d "/statistics/rx_bytes"]); wn = addn(wn, "tx", V["dev/" d "/statistics/tx_bytes"]) }
		ps = ""; pe = ""
		if (per != "live") {
			a = V["hist/active_sim"]; hn = cnt("hist/plans")
			for (i = 0; i < hn; i++) { b = "hist/plans/" i "/"; if (a == "" || V[b "sim"] == a) { wn = addn(wn, "period_down", V[b "down"]); wn = addn(wn, "period_up", V[b "up"]); ps = V[b "period_start"]; pe = V[b "period_end"]; break } }
			if (src == "usage") { ps = V["usage/period_start"]; pe = V["usage/period_end"] }
		}
		o = add(o, "wan", "{" wn "}")
		nrow = 0
		if (src == "bandix") {
			n = cnt("bandix/d")
			for (i = 0; i < n; i++) {
				b = "bandix/d/" i "/"; m = mac(V[b "mac"]); if (m == "" || V[b "conn"] == "router") continue
				nmv = V[b "host"]; sub(/\..*$/, "", nmv)
				R[++nrow] = m; RN[nrow] = LN[m] != "" ? LN[m] : nmv; RD[nrow] = V[b "t_rx_r"] + 0; RU[nrow] = V[b "t_tx_r"] + 0
			}
		} else if (src == "usage") {
			n = cnt("usage/devices")
			for (i = 0; i < n; i++) { b = "usage/devices/" i "/"; m = mac(V[b "mac"]); if (m == "") continue; R[++nrow] = m; RN[nrow] = LN[m]; RD[nrow] = V[b "down"] + 0; RU[nrow] = V[b "up"] + 0 }
		} else {
			nc = cnt("nlbw/columns")
			for (i = 0; i < nc; i++) { c = V["nlbw/columns/" i]; if (c == "mac") cm = i; else if (c == "rx_bytes") cr = i; else if (c == "tx_bytes") ct = i }
			n = cnt("nlbw/data")
			for (i = 0; i < n; i++) { b = "nlbw/data/" i "/"; m = mac(V[b cm]); if (m == "") continue; R[++nrow] = m; RN[nrow] = LN[m]; RD[nrow] = V[b cr] + 0; RU[nrow] = V[b ct] + 0 }
		}
		for (i = 1; i <= nrow; i++) K[i] = RD[i] + RU[i]
		nt = topn(K, nrow, 256, TO)
		out = ""
		for (k = 1; k <= nt; k++) {
			best = TO[k]
			e = add("", "mac", jstr(R[best])); e = adds(e, "name", RN[best]); e = add(e, "down", RD[best]); e = add(e, "up", RU[best])
			out = out (out == "" ? "" : ",") "{" e "}"
		}
		o = add(o, "devices", "[" out "]")
		o = adds(o, "period_start", ps); o = adds(o, "period_end", pe)
		print "{" o "}"
	}' > "$T/traffic.json"
	read -r ka_t < "$T/traffic.json"
	[ "$ka_t" = unsupported ] && ka_fail unsupported "no source has totals for that period"
	printf '%s' "$ka_t"
}
