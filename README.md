# TWRP for Nubia RedMagic 6 (NX669J)

TWRP 3.7.1 recovery port for the **nubia RedMagic 6 (NX669J, SM8350, Android 12, A/B)** — with **working adb inside recovery** and **FBE data decryption** on stock Android 12 firmware.

The stock TWRP build for this device cannot bring up adb in recovery because of three overlapping problems in the USB gadget setup. This repo documents the root cause and ships the fix as a small ramdisk script (`usbup.sh`) plus a self-contained KernelSU/Magisk module that flashes the patched recovery image safely.
<img width="1056" height="2336" alt="efe931b7f8ea789d972007e8d2dd4068" src="https://github.com/user-attachments/assets/2ab6c4b2-5a68-4c7f-93d3-f0df422a9ac1" />


---

## Why adb does not work in stock TWRP

Three independent issues stack up:

1. **Missing `init.recovery.usb.rc`** — TWRP's `init.rc` starts with
   `import /init.recovery.usb.rc`, but that file does not exist in the ramdisk.
2. **`mtp,adb` has no handler** — the TWRP recovery binary sets
   `sys.usb.config=mtp,adb` on boot, but `init.rc` only handles
   `none`, `adb`, `sideload` and `fastboot`. With `mtp,adb` no trigger ever
   writes `UDC`, so the gadget is never bound.
3. **Vendor USB hook rejects the config** — the OEM `ZtemtUSB` hook in
   `gadget_dev_desc_UDC_store()` inspects `sys.usb.config` and returns `-19`
   (ENODEV) unless the value is `adb`/`none`.

Result: `state=not attached`, no pullup, no enumeration.

A naive `echo connect > soft_connect` makes the host enumerate for a few
seconds, but writing it repeatedly forces the host to re-enumerate over and
over until Windows gives up with `VID_0000&PID_0002` (device descriptor
request failed).

## The fix (usbup.sh v26)

- keep `sys.usb.config=adb` pinned (a watchdog rewrites it within 6 s if TWRP's
  MTP helper steals it back to `mtp,adb`)
- let `init` bind `UDC` via its own trigger; only bind manually if it did not
- re-bind `UDC` if it disappears
- issue **one** `soft_connect` only if the gadget is still `not attached`
- restart `adbd` if it dies (a dead adbd closes functionfs and kills USB)
- 5-minute watchdog: if the gadget never reaches `configured`, restore the
  original boot image and reboot

Measured result on device: `state=configured`, `adbd=running` for 6+ minutes,
`adb shell` as root, `/sdcard` mounted.

## What is in this repo

```
module/            KernelSU / Magisk module "twrp_switch"
  module.prop
  action.sh        verify SHA256 -> back up boot_a -> write -> read-back -> reboot
scripts/
  usbup.sh         the recovery-side USB bring-up script (v26)
  init.recovery.qcom.rc
  build.sh         repack the recovery image with magiskboot
docs/
  ROOT_CAUSE.md    full log evidence and timeline
```

The 96 MB recovery image itself is attached to GitHub **Releases**, not
committed here (git is not a good place for a 96 MB binary).

## Using it

### Option A — one-tap module (recommended)

1. Install `twrp_switch-v1.1.zip` (from Releases) in KernelSU or Magisk.
2. Tap the module's **Action** button.
3. It verifies the bundled image SHA256, backs up the current `boot_a` to
   `/data/local/bootsw/boot_a_before.img`, writes the image, reads the whole
   partition back and compares SHA256 again. Only if everything matches does it
   reboot; otherwise it restores the backup and stops.
4. The phone boots into TWRP with adb already working.

To return to Android: `adb reboot`, or restore the Android boot image.

### Option B — manual flash

```sh
fastboot flash boot twrp_nx669j_v26.img
```

If your bootloader does not enumerate over USB (some ZTE builds do not), use
Option A from a rooted system instead.

### Recording the TWRP screen (optional)

The `scripts/` folder also covers the DRM dumb-buffer screen recorder used to
capture TWRP itself (`drmcap` + `rec.sh`). See `docs/` for details; the
aarch64 binaries are in Releases.

## Rebuilding the image

```sh
magiskboot unpack twrp_stock.img          # -> kernel + ramdisk.cpio
magiskboot cpio ramdisk.cpio \
  "add 100755 system/bin/usbup.sh scripts/usbup.sh"
magiskboot repack twrp_stock.img twrp_patched.img
```

The ramdisk also needs `init.recovery.qcom.rc` to start `usbup.sh` on boot:

```
service usbup /system/bin/sh /system/bin/usbup.sh
    class main
    oneshot
    disabled

on boot
    start usbup
```

## Data decryption and compatibility

This recovery **can** decrypt the encrypted `userdata` on NX669J, but only under the
conditions it was built and tested for.

**How it works.** The image holds no disk keys. Like any device-specific TWRP, it asks
the vendor `keymaster` HAL and `vold` (inside the stock `vendor` partition) to unwrap the
FBE key from the TEE. Whether decryption succeeds therefore depends on the phone's
`vendor` still being the one this TWRP was built against.

**Expected to work**

- NX669J on stock Android 12 firmware — original `vendor`, `system`-only OTA is fine.
- `userdata` still encrypted by this device's own TEE (the default state).
- You know the lock-screen PIN / pattern / password; TWRP asks for it on first entry.

Verified on the author's device: `/sdcard` mounts with the full 97 GB `userdata` and
`/data/adb/modules` is readable — if `userdata` were still encrypted, none of that
would be accessible.

> Unlocking the bootloader (mandatory before any boot image can be flashed) wipes
> `userdata` and re-creates the FBE key on first boot. Boot into Android once and set
> up a lock screen before entering TWRP, otherwise there is nothing to decrypt yet.

**Expected to fail**

- Custom ROM, or a replaced / patched `vendor` (different `keymaster` version or interface).
- An OTA that bumped the Android major version and therefore replaced the `vendor` image.
- `userdata` previously formatted or re-encrypted by another recovery or tool.
- A different model (6 Pro / 6S Pro). Do not flash this image on other devices at all.
- Forgotten lock-screen credential.

**What failure looks like.** TWRP prompts for the password and rejects it, or `/sdcard`
shows 0 bytes and no files. `twrp decrypt <password>` is the only thing left to try;
otherwise the only way in is formatting `userdata`, **which erases everything**.

**Scope.** Built and tested for NX669J only (SM8350, Android 12, A/B). Because it borrows
the stock `vendor` blobs, treat any `vendor` change as a new and untested case.

## Known limitations

- adbd in this TWRP build only handles `adb`, not `mtp` — MTP is not available
  in recovery.
- The screen recorder needs the TWRP display to be on; if TWRP blanks the panel
  the CRTC has no framebuffer and nothing can be captured.
- Kernel modules from `/vendor/lib/modules` cannot be loaded in TWRP because
  their vermagic (`5.4.147`) does not match the recovery kernel (`5.4.249`), and
  `CONFIG_MODULE_FORCE_LOAD` is disabled.

## Disclaimer

Flashing boot partitions can brick your device. You are responsible for your own
device. Always keep a copy of your stock `boot_a`.

## Credits

- Maintained by [@sxc11451410086](https://github.com/sxc11451410086)
- TWRP team for the recovery base
- Everyone who reported the adb issue on ZTE/nubia SM8350 devices

## License

MIT — see `LICENSE`.

## Downloads

| File | Size | SHA256 |
| --- | --- | --- |
| `twrp_nx669j_v26.img` | 96.0 MB | `BC0DCAF260670D476DC01FC6F59FA8586FA9D7F93B6F701C70F07AD7C6BF680C` |
| `twrp_switch-v1.1.zip` | 44.3 MB | `58DEE1F516F4C2F75005003A1104D3EFDEA2E898A6BE06B71BAE5F5290CC1BEE` |
