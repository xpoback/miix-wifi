# miix-wifi: Wi-Fi of the Lenovo Miix 300 on Debian 12

For the Wi-Fi chip RTL8723BS (driver `r8723bs`) of the Lenovo Miix 300-10IBY. Two independent parts:

- [`driver/`](#the-corrected-driver): the Wi-Fi driver of Debian's kernel 6.1 with four corrections. Wi-Fi connects at the first attempt, the driver no longer gets stuck when a change of the access point fails, and a requested change no longer fails because of the driver, also in a network with protected management frames.
- [`miix-wifi-guard`](#the-watchdog): a watchdog that reconnects when the connection is lost, for tablets that run unattended, for example as a kiosk.

## The corrected driver

### Slow connecting

With the original driver, connecting can take up to two minutes after a start or after sleep. The log (`journalctl -u wpa_supplicant`) shows failed attempts, most of them after about 6 seconds:

```
CTRL-EVENT-ASSOC-REJECT status_code=1
```

**Cause:** Wi-Fi and Bluetooth share one antenna in this chip. Switching the chip on assigns the antenna to Bluetooth. The driver has to switch it to shared use before it connects, but skips this step when its remembered state says that it is already done. The chip then does not receive the router. A search always forces the switch, so the router still appears in the list of networks.

**Correction:** the switch is also forced before connecting. Patch: [`driver/antenna-fix.patch`](driver/antenna-fix.patch).

| Lenovo Miix 300-10IBY, Debian 12, kernel 6.1.0-59 | Original driver | Corrected driver |
|---|---|---|
| Connecting after a restart, from the first attempt on | 8 to 129 seconds, 2 to 10 attempts (12 restarts) | 0.7 seconds, 1 attempt (1 restart) |
| Driver loaded anew, original and corrected behavior in turns | 12 seconds once, not within 45 seconds twice | 4, 4 and 9 seconds |
| Bluetooth packets lost while Wi-Fi connects | not measured | 0 of 719 |

### Stuck driver

With the original driver, Wi-Fi can stay offline until the tablet restarts or the driver is loaded anew. This can happen after the router changes its channel, or when the tablet changes between two access points. The log repeats:

```
Association request to the driver failed
```

**Cause:** when the driver loses the access point while it searches for it or changes to another one, it reports a failed attempt to connect. The kernel (cfg80211) needs the report of a lost connection. Without it, the kernel still counts Wi-Fi as connected and refuses every new connection with `EALREADY`.

**Correction:** the driver reports the lost connection. Patch: [`driver/disconnect-fix.patch`](driver/disconnect-fix.patch).

The fault was provoked by making the driver ignore everything it receives for a while. Each case ran once per behavior:

| Reception fails while | Original behavior | Corrected behavior |
|---|---|---|
| the driver is connected | stuck, 6 of 6 attempts refused | connected again after 8.8 seconds |
| the driver searches for the router, and a disconnect is requested | stuck, 7 of 7 attempts refused | connected again after 5.8 seconds |
| a change of the access point is requested | stuck, 5 of 5 attempts refused | connected again after 5.4 seconds |

"Stuck" means no connection within 45 seconds after reception was back.

### Failed change of the access point

Before this correction, a change that wpa_supplicant requests while Wi-Fi is connected (`wpa_cli roam`) fails. After about 6 seconds, the log shows `CTRL-EVENT-ASSOC-REJECT status_code=1` or `CTRL-EVENT-DISCONNECTED`, and Wi-Fi is offline until wpa_supplicant connects anew.

**Cause:** the driver keeps the parameters of the new connection (access point, network name, channel) in the same structure as the keys of the old one. Disconnecting from the old access point queues a reset of this structure, and the reset runs after the parameters were written. The driver then waits for the access point on channel 0.

**Correction:** the reset is skipped when a new connection was requested in the meantime. Only the state of the management frame protection of the old connection is cleared. Patch: [`driver/join-fix.patch`](driver/join-fix.patch).

| Requested change (`wpa_cli roam`) | Before | With the correction |
|---|---|---|
| Lenovo Miix 300, kernel 6.1.0-59, to the access point in use: right channel | 0 of 3 | 12 of 12 |
| Connected again after | 11 to 27 seconds | 2.4 to 4.1 seconds, once 9.2 |
| Saphir WinPad 10.1, kernel 6.12.122 with the driver ported, to another access point: right channel | 0 of 20 | 20 of 20 |
| Changed at once, without a disconnect | 0 of 20 | 7 of 20 |
| Connected again after | 7 to 10 seconds | 0.3 seconds when it changed, else 2.4 to 4.2 seconds |

"Before" is the driver with the other two corrections.

### Rejected after a change of the access point

In a network with protected management frames (802.11w), an access point that the tablet has left rejects it for a while when it comes back, or disconnects it right after the change. The log shows `CTRL-EVENT-ASSOC-REJECT status_code=1` or `CTRL-EVENT-DISCONNECTED`. The access point answers with status 30 ("try again later"), but the driver does not pass this number on.

**Cause:** for a change, the driver queues the deauthentication to the old access point. It is sent after the driver has cleared the state of the connection and freed the station, and then it is not protected. The access point ignores it and keeps the association.

**Correction:** the deauthentication is sent before it is queued, while the key is still usable, and the queued command does not send a second one. Patch: [`driver/deauth-fix.patch`](driver/deauth-fix.patch).

| Saphir WinPad 10.1, kernel 6.12.122 with the driver ported, 20 requested changes to the other access point each | Before | With the correction |
|---|---|---|
| Deauthentication to the old access point protected | 0 | 20 |
| Changed at once, without a disconnect | 6 | 19 |
| Connected again after | 0.3 seconds when it changed, else 2.4 to 4.2 seconds | 0.3 to 0.5 seconds when it changed, 1.7 seconds in the one attempt that did not |

| Lenovo Miix 300, kernel 6.1.0-59, requested changes to the access point in use | Before | With the correction |
|---|---|---|
| Changed at once, without a disconnect | 0 of 5 | 9 of 10 |
| Connected again after | 2.4 to 7.1 seconds | 0.4 seconds when it changed, 9.5 seconds in the one attempt that did not |

"Before" is the driver with the other three corrections. Why single changes still fail is not known.

### Limits

Not tested: Bluetooth sound, waking from sleep, other devices with this chip, a change of the router's channel with the corrected driver.

Broadcasts can still stop arriving after the router changes its group key. The watchdog detects this and reconnects.

### Installing the driver

Building it on the tablet takes a few minutes per installed kernel.

```bash
sudo apt install dkms linux-headers-amd64
```

```bash
sudo ./driver/install.sh
```

The driver is built again after every update of the 6.1 kernel. `sudo ./driver/install.sh remove` goes back to the original.

## The watchdog

`miix-wifi-guard` needs NetworkManager. It checks the connection every minute and reconnects when

- the router does not answer, or
- broadcasts no longer arrive. The tablet looks connected then, but other devices cannot find it.

When reconnecting does not help, it restarts the network services. After about five minutes offline, it also reloads the Wi-Fi driver, because the original `r8723bs` can get [stuck](#stuck-driver). Drivers of other Wi-Fi chips are left alone.

### Installing the watchdog

Copy this folder to the tablet, open a terminal in it and run:

```bash
sudo ./install.sh
```

```bash
sudo miix-wifi-guard
```

Both lines should begin with `ok`.

Two programs must not control the Wi-Fi at the same time. LXQt brings ConnMan along. With NetworkManager in use, switch it off:

```bash
sudo systemctl disable --now connman connman-wait-online
```

### Notes

- Log: `journalctl -u miix-wifi-guard`
- It does nothing while Wi-Fi is switched off in the desktop. A connection that is only disconnected comes back within about a minute.
- A router without IPv6 does not answer the broadcast question. The guard then checks the router only.
- Removal: `sudo ./install.sh remove`

## Related projects

- [lenovo-miix-300-linux](https://github.com/xpoback/lenovo-miix-300-linux): the guide, what works and what does not
- [miix-cameras](https://github.com/xpoback/miix-cameras): drivers for both cameras
- [miix-rotate](https://github.com/xpoback/miix-rotate): screen, touch and automatic rotation

## License

Watchdog: MIT, see `LICENSE`. Driver: GPL-2.0, see `driver/LICENSE`. Its source is `drivers/staging/rtl8723bs` from Debian's package `linux-source-6.1`, version 6.1.195-1, by Realtek and the Linux developers.
