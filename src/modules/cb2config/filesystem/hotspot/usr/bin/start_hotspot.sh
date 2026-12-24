#!/bin/bash
# Start the RatOS hotspot if there is no Wi-Fi connection 30s after boot.
sleep 30

if ip link show dev wlan0 | grep -q "state UP"; then
    exit 0
fi

systemctl stop wpa_supplicant@wlan0.service
exec /usr/bin/create_ap --config /etc/create_ap.conf
