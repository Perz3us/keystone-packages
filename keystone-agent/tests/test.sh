#!/bin/sh

HERE=$(cd "$(dirname "$0")/.." && pwd)
FIX="$HERE/tests/fixtures"
W=$(mktemp -d) || exit 1
FAIL=0
PASS=0
PY=${PYTHON:-python}
RPC="$HERE/files/keystone-agent.rpcd"
SETS="aw1000 owrt2305_qmodem owrt2203_qmscript owrt2102_fw3 nomodem"

ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
has() { case $2 in *"$3"*) ok "$1" ;; *) bad "$1 (no '$3' in '$(printf '%s' "$2" | cut -c1-300)')" ;; esac; }
hasnt() { case $2 in *"$3"*) bad "$1 (found '$3')" ;; *) ok "$1" ;; esac; }

mkdir -p "$W/bin" "$W/out" "$W/state"
FAKE_LOG="$W/fake.log"
KA_STATE="$W/state"
export FAKE_LOG KA_STATE

cat > "$W/bin/ubus" <<'X'
#!/bin/sh
[ "$1" = "-t" ] && shift 2
case "$1" in
list)
	if [ -n "$2" ]; then grep -qx "$2" "$FX/ubus/list.txt" && echo "$2" || exit 4; else cat "$FX/ubus/list.txt"; fi
	exit 0
	;;
call)
	echo "ubus $*" >> "$FAKE_LOG"
	f=$(printf '%s_%s' "$2" "$3" | tr . _)
	dev=$(printf '%s' "$4" | sed -n 's/.*"device":"\([^"]*\)".*/\1/p')
	[ -n "$dev" ] && f="${f}_$dev"
	[ -f "$FX/ubus/slow.txt" ] && grep -qx "$2" "$FX/ubus/slow.txt" && exit 7
	[ -f "$FX/ubus/$f.json" ] || exit 4
	cat "$FX/ubus/$f.json"
	;;
esac
X

cat > "$W/bin/uci" <<'X'
#!/bin/sh
echo "uci $*" >> "$FAKE_LOG"
while [ "${1#-}" != "$1" ]; do shift; done
[ "$1" = show ] || exit 1
[ -f "$FX/uci/$2.txt" ] || exit 1
cat "$FX/uci/$2.txt"
X

cat > "$W/bin/fakecmd" <<'X'
#!/bin/sh
n=${0##*/}
echo "$n $*" >> "$FAKE_LOG"
case "$n" in
ip) f="$FX/cmd/ip_$1.txt" ;;
apk|opkg) f="$FX/cmd/${n}_installed.txt" ;;
ping|ping6|traceroute|nslookup) echo "$n output for $*"; exit 0 ;;
timeout) shift; exec "$@" ;;
*) f="$FX/cmd/$n.txt" ;;
esac
[ -f "$f" ] && cat "$f" || exit 1
X
chmod +x "$W/bin/ubus" "$W/bin/uci" "$W/bin/fakecmd"
for n in df ip logread dmesg wg tailscale sysupgrade nlbw fw_printenv tc block top iwinfo apk opkg ping ping6 traceroute nslookup timeout; do
	cp "$W/bin/fakecmd" "$W/bin/$n"
done
PATH="$W/bin:$PATH"
export PATH

sumfix() { (cd "$FIX" && find . -type f | sort | while read -r f; do cksum "$f"; done | cksum); }
SUM0=$(sumfix)

use() {
	FX="$FIX/$1"
	KA_ROOT="$FX/root"
	export FX KA_ROOT
	: > "$FAKE_LOG"
	rm -f "$KA_STATE"/modem.*
}

call() {
	printf '%s' "${2:-{\}}" > "$W/params"
	sh "$RPC" call "$1" < "$W/params"
}

for f in "$RPC" "$HERE"/files/lib/*.sh "$0"; do
	if sh -n "$f" 2>/dev/null; then ok "sh -n $(basename "$f")"; else bad "sh -n $f"; fi
done
if grep -n '^[[:space:]]*#' "$RPC" "$HERE"/files/lib/*.sh "$0" | grep -v ':[0-9]*:#!'; then bad "comments in package code"; else ok "no comments"; fi

use aw1000
L=$(sh "$RPC" list)
for m in info home devices device wifi wifi_key modem router network traffic module diag; do has "list names $m" "$L" "\"$m\""; done
printf '%s' "$L" > "$W/list.json"
SCHEMA=0
if $PY -c 'print(1)' >/dev/null 2>&1; then
	if $PY -c 'import json,sys; json.load(open(sys.argv[1]))' "$W/list.json"; then ok "list is valid JSON"; else bad "list is valid JSON"; fi
	if $PY -c 'import jsonschema' >/dev/null 2>&1; then SCHEMA=1; else echo "skip schema"; fi
else
	echo "skip schema"
fi

check_reply() {
	r=$(cat "$W/out/$1")
	has "$1 v" "$r" '"v":1'
	has "$1 agent" "$r" '"agent":"'
	has "$1 up" "$r" '"up":'
	has "$1 rev" "$r" '"rev":"'
	hasnt "$1 no error" "$r" '"error":'
}

run() {
	call "$2" "$3" > "$W/out/$1.json"
	check_reply "$1.json"
}

MODS="wireless firewall services vpn packages backup reboot parental diagnostics sqm adguard logs storage system passwall phone tools bandix"
for s in $SETS; do
	use $s
	for m in info home devices wifi modem router network; do run "$s.$m" $m; done
	run "$s.full.modem" modem '{"full":true}'
	for p in live month billing; do
		call traffic "{\"period\":\"$p\"}" > "$W/out/$s.traffic_$p.json"
		case $(cat "$W/out/$s.traffic_$p.json") in
		*'"code":"unsupported"'*) rm -f "$W/out/$s.traffic_$p.json"; ok "$s traffic $p unsupported" ;;
		*) check_reply "$s.traffic_$p.json" ;;
		esac
	done
	r=$(call traffic '{"period":"today"}')
	has "$s traffic today unsupported" "$r" '"code":"unsupported"'
	mac=$(sed -n 's/.*"devices":\[{"mac":"\([^"]*\)".*/\1/p' "$W/out/$s.devices.json")
	if [ -n "$mac" ]; then run "$s.device" device "{\"mac\":\"$mac\"}"; else bad "$s has a device to query"; fi
	wid=$(sed -n 's/.*"networks":\[{"id":"\([^"]*\)".*/\1/p' "$W/out/$s.wifi.json")
	if [ -n "$wid" ]; then run "$s.wifi_key" wifi_key "{\"id\":\"$wid\"}"; else bad "$s has a Wi-Fi network"; fi
	if [ $s = aw1000 ] || [ $s = nomodem ]; then ML=$MODS; else ML="wireless services logs"; fi
	for id in $ML; do
		call module "{\"id\":\"$id\"}" > "$W/out/$s.module_$id.json"
		r=$(cat "$W/out/$s.module_$id.json")
		case "$r" in
		*'"code":"unsupported"'*) rm -f "$W/out/$s.module_$id.json"; ok "$s module $id unsupported" ;;
		*) check_reply "$s.module_$id.json" ;;
		esac
	done
	run "$s.diag" diag '{"tool":"ping","host":"127.0.0.1","count":2}'
done

if [ "$SCHEMA" = 1 ]; then
	SJ="$HERE/tests/schema.json"
	for m in info home devices device wifi wifi_key modem router network; do
		if $PY -I "$HERE/tests/validate.py" "$SJ" "reply_$m" "$W"/out/*."$m".json; then ok "schema reply_$m"; else bad "schema reply_$m"; fi
	done
	if $PY -I "$HERE/tests/validate.py" "$SJ" reply_traffic "$W"/out/*.traffic_*.json; then ok "schema reply_traffic"; else bad "schema reply_traffic"; fi
	if $PY -I "$HERE/tests/validate.py" "$SJ" reply_module "$W"/out/*.module_*.json; then ok "schema reply_module"; else bad "schema reply_module"; fi
	if $PY -I "$HERE/tests/validate.py" "$SJ" reply_diag "$W"/out/*.diag.json; then ok "schema reply_diag"; else bad "schema reply_diag"; fi
fi

use nomodem
r=$(call module '{"id":"adguard"}')
has "unsupported module" "$r" '"code":"unsupported"'
r=$(call module '{"id":"nope"}')
has "unknown module id" "$r" '"code":"bad_param"'
r=$(sh "$RPC" call nothing < /dev/null)
has "unknown method" "$r" '"code":"bad_param"'

use aw1000
r=$(call router)
hasnt "temps no hwmon duplicate of thermal" "$r" '"name":"cpu0_thermal"'
has "temps keeps hwmon only sensor" "$r" '"name":"ath11k_hwmon"'
has "temps numbers repeated hwmon name" "$r" '"name":"ath11k_hwmon 2"'
read -r _ c1 c2 c3 c4 c5 c6 c7 _ < "$KA_ROOT/proc/stat"
read -r up _ < "$KA_ROOT/proc/uptime"
printf '%s %s %s\n' "$((${up%%.*} - 5))" "$((c1 + c2 + c3 + c4 + c5 + c6 + c7 - 4000))" "$((c4 + c5 - 1000))" > "$KA_STATE/cpu"
r=$(call router)
case $r in *'"cpu_pct":'[0-9]*) ok "router cpu_pct from previous sample" ;; *) bad "router cpu_pct from previous sample" ;; esac
case $r in *'"data":{'*) ok "router data is an object with cpu state" ;; *) bad "router data is an object with cpu state" ;; esac
if [ "$PY" ] && $PY -c 'print(1)' >/dev/null 2>&1; then
	if printf '%s' "$r" | $PY -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null; then ok "router valid JSON with cpu state"; else bad "router valid JSON with cpu state"; fi
	for m in info home devices wifi modem router network; do
		r=$(call $m)
		if printf '%s' "$r" | $PY -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null; then ok "second call valid JSON $m"; else bad "second call valid JSON $m"; fi
	done
fi
for m in home devices wifi; do
	first=$(call $m)
	rv=$(printf '%s' "$first" | sed -n 's/.*"rev":"\([0-9a-f]*\)".*/\1/p')
	second=$(call $m "{\"rev\":\"$rv\"}")
	has "rev round trip $m same" "$second" '"same":true'
	hasnt "rev round trip $m no data" "$second" '"data"'
done

r=$(call home)
has "home internet" "$r" '"internet":{"up":true,"iface":"modem","device":"wwan0"'
has "home devices" "$r" '"devices":{"online":3,"known":4}'
has "home wifi" "$r" '"wifi":{"radios_up":2,"radios":2,"home_ssid":"NoobWRT"}'
has "home load" "$r" '"load":0.63'
has "home top" "$r" '"top":[{"mac":"02:11:22:33:44:05"'
r=$(call router)
has "router load" "$r" '"load":[0.63,0.65,0.64]'
has "router temps" "$r" '"source":"thermal"'
has "router overlay" "$r" '"overlay":{"total":538476544'
r=$(call network)
has "network wan" "$r" '"wan":true,"kind":"mobile"'
r=$(call devices)
has "devices signal" "$r" '"signal":-26'
has "devices rates" "$r" '"rx_rate":1200900'
hasnt "devices skip the router itself" "$r" '"mac":"ec:6c:9a:aa:bb:10"'
r=$(call traffic '{"period":"month"}')
has "traffic month" "$r" '"period_start":"2026-11-01"'

rm -rf "$W/slowfx"
cp -r "$FIX/aw1000" "$W/slowfx"
echo luci.bandix > "$W/slowfx/ubus/slow.txt"
FX="$W/slowfx"; KA_ROOT="$FX/root"; export FX KA_ROOT
r=$(call home)
has "home timeout error" "$r" '"errors":{"rates":"timeout"}'
has "home timeout keeps data" "$r" '"internet":{"up":true'

use aw1000
r=$(call modem)
has "modem temp" "$r" '"temp":40'
has "modem conn_time" "$r" '"conn_time":19990'
has "modem bands" "$r" '"bands":["B3"'
has "modem mode" "$r" '"mode":"4g"'
hasnt "modem no imei" "$r" '"imei"'
r=$(call modem '{"full":true}')
has "modem imei with full" "$r" '"imei":"350000000000001"'
has "5gmodem cell lock" "$r" '"locks":{"bands":[],"cells":[{"rat":"lte","earfcn":1725,"pci":151}]}'
r=$(call modem)
hasnt "locks only with full" "$r" '"locks"'
r=$(call router)
has "router night lights" "$r" '"lights":{"on":false,"night":true,"night_start":"22:00","night_end":"06:00"}'
r=$(call info)
has "info modem 5gmodem" "$r" '"modem":"5gmodem"'
has "info configs 5gmodem" "$r" '"configs":["wireless","dhcp","firewall","5gmodem"'
has "info subscribe" "$r" '"subscribe":true'

rm -rf "$W/m2"
cp -r "$FIX/aw1000" "$W/m2"
sed -i 's/"mtemp":"[^"]*"/"mtemp":"-"/; /"conn_time_sec"/d; s/"conn_time":"[^"]*"/"conn_time":"0d, 05:16:26"/' "$W/m2/root/tmp/5gmodem/metrics_4_1_.json"
FX="$W/m2"; KA_ROOT="$FX/root"; export FX KA_ROOT
r=$(call modem)
hasnt "junk temp left out" "$r" '"temp"'
has "uptime string to seconds" "$r" '"conn_time":18986'
echo 19900 > "$W/m2/root/tmp/5gmodem/metrics_4_1_.stamp"
r=$(call info)
hasnt "stale stamp is not 5gmodem" "$r" '"modem":"5gmodem"'

use owrt2305_qmodem
r=$(call modem)
has "qmodem ubus mode" "$r" '"mode":"4g"'
has "qmodem ubus rsrp" "$r" '"rsrp":-95'
r=$(call modem '{"full":true}')
has "qmodem ubus sim state" "$r" '"sim":{"iccid":"8994050000000000001","state":"ready"}'
has "qmodem ubus locks" "$r" '"locks":{"bands":["B3","B1"],"cells":[{"rat":"lte","earfcn":1725,"pci":151}]}'
use owrt2203_qmscript
r=$(call modem)
has "qmodem script rsrp" "$r" '"rsrp":-95'
r=$(call modem '{"full":true}')
has "qmodem script sim state" "$r" '"state":"ready"'
has "qmodem script locks" "$r" '"locks":{"bands":["B3"],"cells":[]}'
has "qmodem script band" "$r" '"bands":["B3"]'

use aw1000
LONG=$(awk 'BEGIN { while (i++ < 300) printf "a" }')
for b in ';id' '$(id)' '`id`' '-x' "$LONG"; do
	for spec in 'device:mac' 'wifi_key:id' 'module:id' 'traffic:period' 'diag:host' 'module:grep'; do
		m=${spec%%:*}; k=${spec##*:}
		[ "$b" = -x ] && { [ $spec = wifi_key:id ] || [ $spec = module:grep ]; } && continue
		extra=''
		[ $m = diag ] && extra=',"tool":"ping"'
		[ $m = module ] && [ $k = grep ] && extra=',"id":"logs"'
		: > "$FAKE_LOG"
		r=$(call $m "{\"$k\":\"$b\"$extra}")
		case "$r" in
		*'"code":"bad_param"'*) if [ -s "$FAKE_LOG" ]; then bad "$m $k nothing ran"; else ok "$m.$k rejects '$(printf '%s' "$b" | cut -c1-12)'"; fi ;;
		*) bad "$m.$k accepts '$(printf '%s' "$b" | cut -c1-12)': $(printf '%s' "$r" | cut -c1-120)" ;;
		esac
	done
done
for spec in 'module:{"id":"logs","lines":0}' 'module:{"id":"logs","lines":1001}' 'module:{"id":"logs","kind":"x"}' 'diag:{"tool":"ping","host":"a","count":11}' 'diag:{"tool":"rm","host":"a"}' 'diag:{"tool":"ping","host":"-c"}' 'device:{}'; do
	m=${spec%%:*}
	: > "$FAKE_LOG"
	r=$(call $m "${spec#*:}")
	has "bad $spec" "$r" '"code":"bad_param"'
	[ -s "$FAKE_LOG" ] && bad "bad $spec ran something"
done
r=$(call device '{"mac":"02:11:22:33:44:99"}')
has "unknown device" "$r" '"code":"not_found"'
r=$(call wifi_key '{"id":"nosuch"}')
has "unknown wifi id" "$r" '"code":"not_found"'

r=$(call wifi)
hasnt "wifi has no key" "$r" '"key"'
r=$(call wifi_key '{"id":"default_radio0"}')
has "wifi_key returns key" "$r" '"key":"testkey12345"'
r=$(call module '{"id":"wireless"}')
has "module wireless hides key" "$r" '"key":"__set__"'
hasnt "module wireless no secret" "$r" 'testkey12345'

use nomodem
r=$(call devices)
printf '%s' "$r" | sed 's/},{"mac"/}\n{"mac"/g' > "$W/devlines"
eq "paused only one" "$(grep -c '"paused":true' "$W/devlines")" 1
eq "banned only one" "$(grep -c '"banned":true' "$W/devlines")" 1
has "banned mac" "$(grep '"banned":true' "$W/devlines")" '02:11:22:33:44:03'
has "paused mac" "$(grep '"paused":true' "$W/devlines")" '02:11:22:33:44:01'

rm -rf "$W/many"
cp -r "$FIX/aw1000" "$W/many"
i=10
while [ $i -lt 70 ]; do
	printf '1796369500 02:11:22:33:55:%02x 192.168.1.%d host%d *\n' "$i" "$((i + 100))" "$i" >> "$W/many/root/tmp/dhcp.leases"
	printf '192.168.1.%d dev br-lan lladdr 02:11:22:33:55:%02x REACHABLE\n' "$((i + 100))" "$i" >> "$W/many/cmd/ip_neigh.txt"
	i=$((i + 1))
done
FX="$W/many"; KA_ROOT="$FX/root"; export FX KA_ROOT
t0=$(date +%s)
r=$(call devices)
t1=$(date +%s)
if [ $((t1 - t0)) -le 3 ]; then ok "devices under 3 s"; else bad "devices took $((t1 - t0)) s"; fi
n=$(printf '%s' "$r" | grep -o '"mac":"' | wc -l | tr -d ' ')
if [ "$n" -ge 60 ] && [ "$n" -le 512 ]; then ok "many60 count $n"; else bad "many60 count $n"; fi
r=$(call traffic)
n=$(printf '%s' "$r" | grep -o '"mac":"' | wc -l | tr -d ' ')
if [ "$n" -le 256 ]; then ok "traffic list capped"; else bad "traffic list capped"; fi

use aw1000
r=$(call diag '{"tool":"ping","host":"127.0.0.1"}')
has "diag output" "$r" '"output":"ping output for -c 4 -W 2 127.0.0.1'
has "diag code" "$r" '"code":0'
has "diag ping args" "$(cat "$FAKE_LOG")" 'ping -c 4 -W 2 127.0.0.1'
mkdir -p "$KA_STATE/diag.lock"
date +%s > "$KA_STATE/diag.lock/ts"
r=$(call diag '{"tool":"ping","host":"127.0.0.1"}')
has "diag busy" "$r" '"code":"busy"'
rm -rf "$KA_STATE/diag.lock"

newfx() {
	rm -rf "$W/$2"
	cp -r "$FIX/$1" "$W/$2"
	FX="$W/$2"; KA_ROOT="$FX/root"; export FX KA_ROOT
	: > "$FAKE_LOG"
	rm -f "$KA_STATE"/modem.*
}

newfx aw1000 q1
printf '%s\n' "wireless.default_radio0.ssid='Bob'\\''s \"Net\"'" "wireless.default_radio0.key='pa'\\''ss'" >> "$W/q1/uci/wireless.txt"
r=$(call wifi)
has "ucload undoes quote in ssid" "$r" '"ssid":"Bob'"'"'s \"Net\""'
r=$(call wifi_key '{"id":"default_radio0"}')
has "wifi_key ssid unquoted" "$r" '"ssid":"Bob'"'"'s \"Net\""'
has "wifi_key key unquoted" "$r" '"key":"pa'"'"'ss"'
r=$(call wifi_key '{"id":"default_radio0","note":"id"}')
has "ka_param skips a value equal to the key" "$r" '"key":"pa'"'"'ss"'

newfx aw1000 q2
sed -i 's/"ssid": "NoobWRT"/"ssid": "x\\"y\\u00e9\\ud83d\\ude00"/g' "$W/q2/ubus/network_wireless_status.json"
r=$(call home)
has "jrs decodes escapes and unicode" "$r" '"home_ssid":"x\"y'"$(printf '\303\251\360\237\230\200')"'"'

newfx aw1000 q3
printf '1796369500 02:11:22:33:66:01 192.168.1.50 bad\377name *\n' >> "$W/q3/root/tmp/dhcp.leases"
r=$(call devices)
has "invalid utf8 replaced" "$r" '"hostname":"bad'"$(printf '\357\277\275')"'name"'
case $r in *"$(printf '\377')"*) bad "invalid byte left in reply" ;; *) ok "no invalid byte in reply" ;; esac

o=$( . "$HERE/files/lib/envelope.sh"; T=$W; export T; E=$(printf '\303\251\303\251\303\251\303\251\303\251'); printf '%s\n%s\n%s\n' "$E" "$E" "$E" | ka_esc 22 )
eq "ka_esc cuts at a line end" "$(printf '%s' "$o" | tr -d '\n' | wc -c | tr -d ' ')" 20
hasnt "ka_esc cut is clean" "$o" "$(printf '\357\277\275')"
o=$( . "$HERE/files/lib/envelope.sh"; A_s=$(printf '\303\251\303\251\303\251\nb\303\251\303\251'); export A_s; ka_awk 'BEGIN { print cutline(ENVIRON["A_s"], 9) }' )
eq "cutline cuts at a line end" "$o" "$(printf '\303\251\303\251\303\251')"

o=$( . "$HERE/files/lib/envelope.sh"; t0=$(date +%s); { ka_timed 1 sleep 8; } 2>/dev/null; r=$?; t1=$(date +%s); echo "$KA_TIMEDOUT $r $((t1 - t0))" )
set -- $o
eq "ka_timed kills a stuck command" "$1" 1
if [ "$2" -ne 0 ]; then ok "ka_timed returns failure"; else bad "ka_timed returns failure"; fi
if [ "$3" -le 3 ]; then ok "ka_timed within limit"; else bad "ka_timed took $3 s"; fi
o=$( . "$HERE/files/lib/envelope.sh"; ka_timed 5 true; echo "[$KA_TIMEDOUT] $?" )
eq "ka_timed passes a quick command" "$o" "[] 0"

newfx owrt2203_qmscript qs
printf '#!/bin/sh\nsleep 30\n' > "$W/qs/root/usr/share/qmodem/modem_ctrl.sh"
t0=$(date +%s)
r=$(call home)
t1=$(date +%s)
if [ $((t1 - t0)) -le 8 ]; then ok "home survives a stuck modem script"; else bad "home took $((t1 - t0)) s with a stuck modem script"; fi
has "home keeps data with a stuck modem" "$r" '"internet":'

use owrt2305_qmodem
call home > /dev/null
call modem > /dev/null
eq "modem key values cached between polls" "$(grep -c 'qmodem cell_info' "$FAKE_LOG")" 1

newfx owrt2305_qmodem q4
sed -i 's/"SIM Status", "value": "ready"/"SIM Status", "value": "MT is waiting SIM PIN to be given"/' "$W/q4/ubus/qmodem_cell_info.json"
r=$(call modem '{"full":true}')
has "qmodem sim pin is locked" "$r" '"state":"locked"'
sed -i 's/MT is waiting SIM PIN to be given/miss/' "$W/q4/ubus/qmodem_cell_info.json"
rm -f "$KA_STATE"/modem.*
r=$(call modem '{"full":true}')
has "qmodem sim miss is missing" "$r" '"state":"missing"'
sed -i 's/"value": "miss"/"value": "MT is waiting network personalization"/' "$W/q4/ubus/qmodem_cell_info.json"
rm -f "$KA_STATE"/modem.*
r=$(call modem '{"full":true}')
has "qmodem sim other is unknown" "$r" '"state":"unknown"'
newfx nomodem pz
cat >> "$FX/uci/firewall.txt" <<'X'
firewall.blk=rule
firewall.blk.name='Kids block'
firewall.blk.src_mac='02:11:22:33:44:05' '02:11:22:33:44:07'
firewall.blk.target='drop'
firewall.off=rule
firewall.off.name='Old stop'
firewall.off.src_mac='02:11:22:33:44:03'
firewall.off.target='STOP'
firewall.off.enabled='0'
X
r=$(call devices)
printf '%s' "$r" | sed 's/},{"mac"/}\n{"mac"/g' > "$W/devlines"
eq "paused by drop rules and lists" "$(grep -c '"paused":true' "$W/devlines")" 3
has "paused list mac" "$(grep '"paused":true' "$W/devlines")" '02:11:22:33:44:07'
hasnt "disabled stop rule not paused" "$(grep '"paused":true' "$W/devlines")" '02:11:22:33:44:03'

newfx aw1000 q5
r=$(call modem '{"full":true}')
has "5gmodem registered sim is ready" "$r" '"state":"ready"'
for pair in 'SIM not inserted:missing' 'SIM PIN required:locked' 'PH-NET PIN:locked' 'SIM PUK required:locked' 'SIM failure:error' 'SIM busy:error' 'eSIM has no profile:missing'; do
	sed -i "s/\"registration\":\"[^\"]*\"/\"registration\":\"${pair%%:*}\"/" "$W/q5/root/tmp/5gmodem/metrics_4_1_.json"
	r=$(call modem '{"full":true}')
	has "5gmodem ${pair%%:*}" "$r" "\"state\":\"${pair##*:}\""
done

newfx aw1000 q6
sed -i 's/"period_start": *"[^"]*"/"period_start": "2026-11-15"/' "$W/q6/ubus/keystone_devices_usage.json"
r=$(call traffic '{"period":"today"}')
has "traffic today unsupported" "$r" '"code":"unsupported"'
r=$(call traffic '{"period":"month"}')
has "traffic month unsupported when the period is not a calendar month" "$r" '"code":"unsupported"'
r=$(call traffic '{"period":"billing"}')
has "traffic billing keeps its period" "$r" '"period_start":"2026-11-15"'

newfx owrt2102_fw3 q7
cat > "$W/q7/ubus/network_wireless_status.json" <<'EOF'
{"radio0":{"up":true,"config":{"channel":"6"},"interfaces":[{"section":"default_radio0","ifname":"phy0-ap0","config":{"mode":"ap","ssid":"OpenWrt_2G","network":["lan"]}}]},
"radio1":{"up":true,"config":{"channel":"40"},"interfaces":[{"section":"default_radio1","ifname":"phy1-ap0","config":{"mode":"ap","ssid":"","network":["lan"]}}]}}
EOF
printf '\niwinfo\n' >> "$W/q7/ubus/list.txt"
echo '{"channel":6,"txpower":17,"htmode":"HT20","country":"US"}' > "$W/q7/ubus/iwinfo_info_phy0-ap0.json"
echo '{"channel":40,"txpower":23,"htmode":"HT40","country":"US"}' > "$W/q7/ubus/iwinfo_info_phy1-ap0.json"
r=$(call wifi)
has "21.02 radio0 gets its own txpower" "$r" '"id":"radio0","band":"2g","channel":6,"auto_channel":false,"htmode":"HT20","txpower":17'
has "21.02 radio1 gets its own txpower" "$r" '"id":"radio1","band":"5g","channel":40,"auto_channel":false,"htmode":"HT40","txpower":23'

newfx nomodem q8
mkdir -p "$W/q8/root/usr/bin"
printf '#!/bin/sh\n' > "$W/q8/root/usr/bin/mmcli"
chmod +x "$W/q8/root/usr/bin/mmcli"
cat > "$W/bin/mmcli" <<'EOF'
#!/bin/sh
case "$1" in
-L) echo "    /org/freedesktop/ModemManager1/Modem/0 [Quectel] EC25-E" ;;
-m) printf 'modem.generic.model                 : EC25\nmodem.3gpp.operator-name            : Foo\nmodem.generic.sim                   : /org/freedesktop/ModemManager1/SIM/0\n' ;;
esac
EOF
chmod +x "$W/bin/mmcli"
r=$(call info)
has "modemmanager lists its modems" "$r" '"modems":[{"id":"0","label":"[Quectel] EC25-E"}]'
r=$(call modem '{"id":"0"}')
has "modemmanager id branch works" "$r" '"source":"modemmanager","id":"0"'
r=$(call modem '{"id":"7"}')
has "modemmanager unknown id" "$r" '"code":"not_found"'
rm -f "$W/bin/mmcli"

use aw1000
call home > /dev/null
hasnt "home does not read the firewall config" "$(cat "$FAKE_LOG")" 'show firewall'
: > "$FAKE_LOG"
call devices > /dev/null
has "devices reads the firewall config" "$(cat "$FAKE_LOG")" 'show firewall'

newfx nomodem q9
echo '/dev/sda1 3907024 1000 3000 1% /mnt/sda1' >> "$W/q9/cmd/df.txt"
echo '/dev/sda1 /mnt/sda1 ext4 rw 0 0' >> "$W/q9/root/proc/mounts"
echo '/dev/sda1: UUID="abcd" LABEL="My Disk" TYPE="ext4"' > "$W/q9/cmd/block.txt"
r=$(call router)
has "external storage has a label" "$r" '"mount":"/mnt/sda1","fs":"ext4","label":"My Disk"'

mkdir "$KA_STATE/t.4000000"
call info > /dev/null
if [ -d "$KA_STATE/t.4000000" ]; then bad "stale work dir removed"; else ok "stale work dir removed"; fi

use aw1000

eq "fixtures unchanged" "$(sumfix)" "$SUM0"
rm -f "$KA_STATE"/modem.*
if [ -z "$(ls "$KA_STATE" | grep -v '^cpu$')" ]; then ok "state dir clean"; else bad "state dir left files: $(ls "$KA_STATE")"; fi

rm -rf "$W"
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
