#!/bin/sh

ka_check_wifi_key() {
	ka_param id || ka_fail bad_param "id is required"
	ka_is_wifi_id "$KA_PV" || ka_fail bad_param "id is not valid"
	KA_WID=$KA_PV
}

ka_m_wifi_key() {
	ka_uci_show wireless > "$T/uci_wl.txt"
	A_id=$KA_WID
	export A_id
	ka_awk '
	BEGIN {
		ucload(ENVIRON["T"] "/uci_wl.txt"); s = "wireless." ENVIRON["A_id"]
		if (UT[s] != "wifi-iface") exit
		o = adds("", "ssid", UO[s, "ssid"]); o = adds(o, "encryption", UO[s, "encryption"]); o = adds(o, "key", UO[s, "key"])
		print "{" o "}"
	}' > "$T/key.json"
	[ -s "$T/key.json" ] || ka_fail not_found "no such Wi-Fi network"
	cat "$T/key.json"
}

ka_m_wifi() {
	ka_sta_prepare lite
	: > "$T/radioif.tsv"
	if ka_has_obj iwinfo; then
		ka_i=0
		ka_seen=" "
		while IFS=$KA_SEP read -r ka_if ka_ss ka_bd ka_rd <&3; do
			ka_i=$((ka_i + 1))
			case "$ka_seen" in *" $ka_rd "*) continue ;; esac
			ka_seen="$ka_seen$ka_rd "
			printf '%s\t%s\n' "$ka_rd" "$ka_i" >> "$T/radioif.tsv"
			ka_fetch "wi$ka_i" iwinfo info "{\"device\":\"$ka_if\"}" wifi || true
			ka_fetch "wf$ka_i" iwinfo freqlist "{\"device\":\"$ka_if\"}" wifi || true
		done 3< "$T/ifaces.tsv"
	fi
	ka_awk '
	function mapband(b, h) { if (b == "2g" || b == "5g" || b == "6g" || b == "60g") return b; if (h == "11a") return "5g"; if (h == "11g" || h == "11b") return "2g"; return "" }
	BEGIN {
		T = ENVIRON["T"]
		loadj(T "/wstat.raw", "wstat"); ucload(T "/uci_wl.txt")
		while ((getline l < (T "/radioif.tsv")) > 0) { split(l, f, "\t"); RN[f[1]] = f[2]; loadj(T "/wi" f[2] ".raw", "wi" f[2]); loadj(T "/wf" f[2] ".raw", "wf" f[2]) }
		while ((getline l < (T "/sta.tsv")) > 0) { split(l, f, "\t"); if (!((f[2], f[1]) in SS)) { SS[f[2], f[1]] = 1; STC[f[2]]++ } }
		ro = ""; no = ""
		for (s = 1; s <= UNS; s++) {
			sc = US[s]; id = substr(sc, 10)
			if (UT[sc] == "wifi-device") {
				n = RN[id]; w = "wstat/" id "/"
				band = mapband(UO[sc, "band"], UO[sc, "hwmode"]); if (band == "") band = mapband(V[w "config/band"], "")
				e = adds("", "id", id); e = addj(e, "band", band)
				ch = UO[sc, "channel"]; auto = (ch == "auto" || ch == "")
				if (n != "" && isnum(V["wi" n "/channel"]) && V["wi" n "/channel"] + 0 > 0) lc = V["wi" n "/channel"]; else lc = ""
				if (auto) { if (lc == "") lc = V[w "config/channel"]; ch = lc }
				e = addn(e, "channel", ch); e = addb(e, "auto_channel", auto)
				e = adds(e, "htmode", UO[sc, "htmode"] != "" ? UO[sc, "htmode"] : V["wi" n "/htmode"])
				tp = n != "" ? V["wi" n "/txpower"] : ""; if (tp == "") tp = UO[sc, "txpower"]
				e = addn(e, "txpower", tp)
				cty = UO[sc, "country"]; if (cty == "" && n != "") cty = V["wi" n "/country"]
				e = adds(e, "country", cty)
				e = addb(e, "up", V[w "up"] == "true")
				e = addb(e, "disabled", UO[sc, "disabled"] == "1" || V[w "disabled"] == "true")
				if (n != "") {
					hm = ""; k = cnt("wi" n "/hwmodes")
					for (j = 0; j < k; j++) hm = hm (hm == "" ? "" : ",") str(V["wi" n "/hwmodes/" j])
					if (hm != "") e = add(e, "hwmodes", "[" hm "]")
					cl = ""; k = cnt("wf" n "/results")
					for (j = 0; j < k; j++) if (V["wf" n "/results/" j "/restricted"] != "true" && isnum(V["wf" n "/results/" j "/channel"])) cl = cl (cl == "" ? "" : ",") V["wf" n "/results/" j "/channel"]
					if (cl != "") e = add(e, "channels", "[" cl "]")
				}
				ro = ro (ro == "" ? "" : ",") "{" e "}"
			}
		}
		nr = keys("wstat", rk)
		for (s = 1; s <= UNS; s++) {
			sc = US[s]
			if (UT[sc] != "wifi-iface") continue
			id = substr(sc, 10); rad = UO[sc, "device"]; ss = UO[sc, "ssid"]; md = UO[sc, "mode"]; if (md == "") md = "ap"
			ifn = ""; up = 0
			ni = cnt("wstat/" rad "/interfaces")
			for (j = 0; j < ni; j++) {
				b = "wstat/" rad "/interfaces/" j "/"
				if (!((rad, j) in USED) && (V[b "section"] == id || (V[b "config/ssid"] == ss && V[b "config/mode"] == md))) { USED[rad, j] = 1; ifn = V[b "ifname"]; up = (V["wstat/" rad "/up"] == "true" && UO[sc, "disabled"] != "1"); break }
			}
			e = adds("", "id", id); e = adds(e, "radio", rad); e = add(e, "ssid", str(ss)); e = adds(e, "mode", md); e = adds(e, "encryption", UO[sc, "encryption"])
			e = addb(e, "hidden", UO[sc, "hidden"] == "1"); e = addb(e, "disabled", UO[sc, "disabled"] == "1"); e = addb(e, "up", up)
			e = adds(e, "ifname", ifn)
			g = (UO[sc, "isolate"] == "1"); nl = ""; k = split(UV[sc, "network"], na, "\001")
			for (j = 1; j <= k; j++) { nl = nl (nl == "" ? "" : ",") str(na[j]); if (na[j] != "lan" && na[j] != "") g = 1 }
			e = add(e, "network", "[" nl "]"); e = addb(e, "guest", g)
			e = add(e, "stations", STC[ifn] + 0)
			mf = UO[sc, "macfilter"]; if (mf != "allow" && mf != "deny") mf = "disable"
			e = add(e, "macfilter", jstr(mf)); e = add(e, "maclist_count", UC[sc, "maclist"] + 0)
			no = no (no == "" ? "" : ",") "{" e "}"
		}
		print "{\"radios\":[" ro "],\"networks\":[" no "]}"
	}'
}
