# Root cause: why adb is dead in TWRP on NX669J

Device: nubia RedMagic 6, NX669J, SM8350, Android 12, A/B, slot `_a`
Recovery: TWRP 3.7.1_12-NX669J-TG
Kernel: `5.4.249-nh-gf49a1995a03c`

## Symptom

```
# cat /sys/class/udc/a600000.dwc3/state
not attached
# getprop sys.usb.config
mtp,adb
# getprop init.svc.adbd
stopped
```

No USB device shows up on the host at all. `dmesg` shows:

```
[ZtemtUSB] [gadget_dev_desc_UDC_store: 322] probe driver the prop of sys.usb.config is (efault).
configfs-gadget a600000.dwc3: failed to start g1: -19
```

## Three problems

### 1. `init.recovery.usb.rc` does not exist

TWRP's `init.rc` begins with:

```
import /init.recovery.usb.rc
```

but the ramdisk only contains `init.recovery.qcom.rc`,
`init.recovery.service.rc`, `init.recovery.hlthchrg.rc` and
`init.recovery.ldconfig.rc`. So the import silently fails and all the USB setup
must come from `init.rc` itself.

### 2. `mtp,adb` has no write-UDC trigger

`init.rc` has configfs branches only for:

```
on property:sys.usb.config=none     ...
on property:sys.usb.config=adb      ...
on property:sys.usb.config=sideload ...
on property:sys.usb.config=fastboot ...
```

The TWRP recovery binary sets `sys.usb.config=mtp,adb` on startup (there is an
MTP helper in it), which matches **none** of those branches, so the `UDC` file
is never written and the gadget is never bound.

### 3. The OEM hook rejects unknown config values

The vendor `ZtemtUSB` code inside `gadget_dev_desc_UDC_store()` checks
`sys.usb.config`. If the value is not something it recognizes (`adb`, `none`),
it refuses the bind and returns `-19` (ENODEV). This is the
`failed to start g1: -19` line.

Because of this, even a manual `echo a600000.dwc3 > UDC` fails while the config
is still `mtp,adb`.

## Why `soft_connect` only half-works

Writing `connect` to `/sys/class/udc/a600000.dwc3/soft_connect` forces a pullup
even when `UDC` was not bound through configfs. The host then enumerates and adb
works — **for a few seconds**. But:

- writing `soft_connect` again while already bound triggers a second pullup and
  the host re-enumerates;
- Windows fails that re-enumeration and the device turns into
  `VID_0000&PID_0002` (device descriptor request failed);
- repeated writes (e.g. every 1.5 s) keep the host in a reset loop and adb never
  appears at all.

Measured timeline of a naive attempt:

```
35.83  configfs-gadget gadget: high-speed config #1: b     <- enumerated, adb up
36.63  dwc3-gadget is already bound to configfs-gadget     <- soft_connect again
36.63  [ZtemtUSB] dwc3_gadget_pullup: is_on is 1
36.69  DWC3_CONTROLLER_PULLUP received
...    host stuck at VID_0000&PID_0002, adb gone
```

## What v26 does instead

```sh
setprop sys.usb.configfs 1
echo peripheral > /sys/devices/platform/soc/a600000.ssusb/mode
setprop sys.usb.config adb
# wait for init to bind UDC; bind manually only if it did not
# one soft_connect only if still not attached
# watchdog loop: if cfg != adb -> setprop adb; if UDC empty -> bind
```

Key detail: the watchdog rewrites `sys.usb.config` back to `adb` within 6
seconds whenever the TWRP MTP helper sets it to `mtp,adb`. That single change is
what makes the gadget stay bound; without it the config flips back and USB dies.

## Verified result

```
guard: cfg=[mtp,adb] -> adb
guard n=5  cfg=adb state=[configured] adbd=running
...
state=configured  adbd=running  ffs=1  udc=a600000.dwc3
```

Continuous `configured` for 6+ minutes, `adb shell` as uid 0, `/sdcard`
mounted.

## Other dead ends (do not retry)

- `insmod /vendor/lib/modules/5.4-gki/*.ko` → `Exec format error`, vermagic is
  `5.4.147` vs kernel `5.4.249`; `CONFIG_MODULE_FORCE_LOAD` is off, so
  `--force` is impossible.
- `fastboot boot` → the bootloader does not enumerate USB on this device.
- Setting only `mode=peripheral` or only `usb_role` → stays `not attached`.