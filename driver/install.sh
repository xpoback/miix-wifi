#!/bin/sh
# Usage: sudo ./install.sh          on the tablet: builds and loads the corrected Wi-Fi driver r8723bs
#        sudo ./install.sh remove   goes back to the driver of the kernel
# dkms builds it for all installed 6.1 kernels that have headers, and again after every update of the 6.1 kernel.
# Wi-Fi is off for some seconds at the end, so an SSH connection can break.
set -e
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo 'run: sudo ./install.sh' >&2; exit 1; }
PATH=$PATH:/usr/sbin:/sbin
name=miixwifi version=1.3 kernel=$(uname -r)
command -v dkms >/dev/null || { echo 'needs dkms: sudo apt install dkms linux-headers-amd64' >&2; exit 1; }
if [ "$1" != remove ]; then
	case $kernel in 6.1.*) ;; *) echo "made for the 6.1 kernels of Debian 12, running is $kernel" >&2; exit 1;; esac
	[ -d "/lib/modules/$kernel/build" ] || { echo "needs the kernel headers: sudo apt install linux-headers-$kernel" >&2; exit 1; }
fi
for installed in $(dkms status "$name" | sed -n "s|^$name/\([^,:]*\).*|\1|p" | sort -u); do
	dkms remove "$name/$installed" --all
	rm -rf "/usr/src/$name-$installed"
done
rm -rf "/usr/src/$name-$version"
if [ "$1" != remove ]; then
	mkdir "/usr/src/$name-$version"
	cp -R dkms.conf rtl8723bs/* "/usr/src/$name-$version/"
	chown -R root:root "/usr/src/$name-$version"
	dkms add "$name/$version"
	for build in /lib/modules/6.1.*/build; do
		[ ! -d "$build" ] || dkms install "$name/$version" -k "$(basename "$(dirname "$build")")"
	done
	# dkms leaves out a module that does not count as newer than the one of the kernel.
	[ -e "/lib/modules/$kernel/updates/dkms/r8723bs.ko" ] || { echo "not installed for the running kernel $kernel" >&2; exit 1; }
fi
# modprobe -r would also unload cfg80211, and wpa_supplicant would fall back to its old interface.
[ ! -d /sys/module/r8723bs ] || rmmod r8723bs
modprobe r8723bs || { echo 'the driver does not load, see dmesg' >&2; exit 1; }
echo "loaded: $(modinfo -n r8723bs)"
