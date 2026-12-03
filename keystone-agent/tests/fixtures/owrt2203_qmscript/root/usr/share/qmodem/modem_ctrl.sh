#!/bin/sh
# Fake QModem script that prints one-line JSON
case "$1" in
cell_info)
    echo '{"modem_info":[{"key":"RSRP","value":"-95","unit":"dBm"},{"key":"RSRQ","value":"-11","unit":"dB"},{"key":"SINR","value":"17","unit":"dB"},{"key":"RSSI","value":"-70","unit":"dBm"},{"key":"Operator","value":"TestOperator"},{"key":"Network_Mode","value":"LTE"},{"key":"IMEI","value":"350000000000001"},{"key":"ICCID","value":"8994050000000000001"},{"key":"SIM Status","value":"ready"},{"key":"Temperature","value":"35","unit":"C"}]}'
    ;;
get_current_band)
    echo '{"current_band":{"status":"ok","network_mode":"LTE","cells":[{"role":"pcc","rat":"LTE","band":"3","band_name":"B3","channel":"1725","pci":"151","dl_bandwidth":"20"}]}}'
    ;;
get_neighborcell)
    echo '{"neighborcell":{"lockcell_status":{"LTE":"unlocked","NR":"unlocked"},"LTE":[],"NR":[]}}'
    ;;
get_lockband)
    echo '{"lockband":{"LTE":{"available_band":[{"band_id":"3","band_name":"LTE_B3"}],"lock_band":["3"]}}}'
    ;;
esac