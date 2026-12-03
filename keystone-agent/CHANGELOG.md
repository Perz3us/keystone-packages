# keystone-agent changelog

## 1.0.1

- The router no longer shows up in its own device list as a wired device

## 1.0.0

- First release. One ubus call per screen with merged data from system, network, wireless, DHCP leases, modem stacks, bandix, and keystone packages.
- Methods: info, home, devices, device, wifi, wifi_key, modem, router, network, traffic, module, diag.
- Rev-based polling with same-reply optimization.
- Section errors for partial failures (timeout, missing, bad_data, denied).
- Works on OpenWrt 19.07–25.12, opkg and apk, fw3 and fw4, all modem stacks.