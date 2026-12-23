#!/system/bin/sh
# NX669J TWRP usbup v26
# v25 日志根因：TWRP recovery 主程序会 setprop sys.usb.config mtp,adb，
# 但 init.rc 里没有 mtp,adb 的 configfs 分支，所以 UDC 永远不写；
# 而 ZtemtUSB 的 UDC_store 钩子看到 cfg 不是 adb/none 就拒绝绑定（-19）。
# v26：持续守护 cfg=adb（防被抢回），UDC 绑定交给 init trigger / 手动补，
# 只在仍 not attached 时 soft_connect 一次，绝不重复。

LOG=/tmp/usbup.log
[ -d /tmp ] || mkdir /tmp
exec >>$LOG 2>&1
echo "=== usbup v26 start $(date) pid=$$ ==="

SS=/sys/devices/platform/soc/a600000.ssusb
BOOTDEV=""
for p in /dev/block/by-name/boot_a /dev/block/bootdevice/by-name/boot_a; do
    [ -e "$p" ] && BOOTDEV="$p" && break
done

mount /data 2>/dev/null

dump() {
    D=""
    for c in /data/local/tmp /tmp; do
        mkdir -p "$c" 2>/dev/null
        if touch "$c/.w" 2>/dev/null; then
            rm -f "$c/.w"
            D="$c"
            break
        fi
    done
    [ -n "$D" ] || return
    {
        echo "==== $(date) ===="
        echo "state=$(cat /sys/class/udc/*/state 2>/dev/null)"
        echo "adbd=$(getprop init.svc.adbd) ffs=$(getprop sys.usb.ffs.ready) cfg=$(getprop sys.usb.config) cfs=$(getprop sys.usb.configfs) udc=$(cat /config/usb_gadget/g1/UDC 2>/dev/null)"
        echo "-- dmesg --"
        dmesg | tail -n 30
        echo "-- usbup --"
        tail -n 40 "$LOG"
    } >> "$D/usbup_v26.log"
}

# 看门狗：5 分钟后若仍无 USB 就回退
(
    sleep 300
    ST=$(cat /sys/class/udc/*/state 2>/dev/null | head -n1)
    case "$ST" in
        configured|attached)
            echo "WD ok [$ST]"
            ;;
        *)
            echo "WD fail [$ST] -> restore"
            dump
            mount /data 2>/dev/null
            if [ -e /data/local/bootsw/android.img ] && [ -n "$BOOTDEV" ]; then
                dd if=/data/local/bootsw/android.img of="$BOOTDEV" bs=4096 2>&1
                sync
                echo "WD restored, rebooting"
                reboot
            else
                echo "WD cannot restore"
            fi
            ;;
    esac
) &

for d in /sys/devices/system/cpu/cpufreq/policy*/ /sys/devices/system/cpu/cpu*/cpufreq/; do
    [ -d "$d" ] || continue
    echo performance > "$d/scaling_governor" 2>/dev/null
done

mkdir -p /dev/block/bootdevice 2>/dev/null
ln -sfn /dev/block/by-name /dev/block/bootdevice/by-name 2>/dev/null

UDC=""
i=0
while [ $i -lt 30 ]; do
    UDC=$(ls /sys/class/udc 2>/dev/null | head -n1)
    [ -n "$UDC" ] && break
    sleep 1
    i=$((i+1))
done
echo "UDC=[$UDC] waited=${i}s"

if [ -n "$UDC" ]; then
    setprop sys.usb.controller "$UDC"
    setprop sys.usb.configfs 1
    [ -e "$SS/mode" ] && echo peripheral > "$SS/mode" 2>/dev/null

    setprop sys.usb.config adb
    echo "set cfg=adb, now=$(getprop sys.usb.config)"

    # 等 init 的 trigger 完成 ffs + UDC
    i=0
    while [ $i -lt 45 ]; do
        R=$(getprop sys.usb.ffs.ready)
        B=$(cat /config/usb_gadget/g1/UDC 2>/dev/null)
        if [ "$R" = "1" ] && [ -n "$B" ]; then break; fi
        sleep 1
        i=$((i+1))
    done
    echo "after wait: ffs=$(getprop sys.usb.ffs.ready) adbd=$(getprop init.svc.adbd) udc=[$(cat /config/usb_gadget/g1/UDC 2>/dev/null)] state=[$(cat /sys/class/udc/$UDC/state 2>/dev/null)] cfg=$(getprop sys.usb.config)"

    # UDC 没绑就手动补（此时 cfg 已是 adb，钩子会放行）
    if [ -z "$(cat /config/usb_gadget/g1/UDC 2>/dev/null)" ]; then
        echo "udc empty, manual bind"
        rm -f /config/usb_gadget/g1/configs/b.1/f1
        ln -s /config/usb_gadget/g1/functions/ffs.adb /config/usb_gadget/g1/configs/b.1/f1
        echo "$UDC" > /config/usb_gadget/g1/UDC
        sleep 2
    fi

    i=0
    while [ $i -lt 10 ]; do
        A=$(getprop init.svc.adbd)
        [ "$A" = "running" ] && break
        start adbd 2>/dev/null
        sleep 1
        i=$((i+1))
    done

    S=$(cat /sys/class/udc/$UDC/state 2>/dev/null)
    if [ "$S" != "configured" ] && [ "$S" != "attached" ]; then
        echo "still [$S], soft_connect once"
        [ -e "/sys/class/udc/$UDC/soft_connect" ] && echo connect > "/sys/class/udc/$UDC/soft_connect" 2>/dev/null
        sleep 3
    fi
    echo "final: cfg=$(getprop sys.usb.config) adbd=$(getprop init.svc.adbd) state=[$(cat /sys/class/udc/$UDC/state 2>/dev/null)]"
    dump

    # 守护：cfg 被 TWRP 抢回就改回来；UDC 掉了就重绑；只记录状态
    (
        n=1
        while [ $n -le 30 ]; do
            sleep 6
            C=$(getprop sys.usb.config)
            if [ "$C" != "adb" ]; then
                echo "guard: cfg=[$C] -> adb"
                setprop sys.usb.config adb
                sleep 2
            fi
            U=$(cat /config/usb_gadget/g1/UDC 2>/dev/null)
            if [ -z "$U" ]; then
                echo "guard: udc empty -> bind"
                [ -e /config/usb_gadget/g1/configs/b.1/f1 ] || ln -s /config/usb_gadget/g1/functions/ffs.adb /config/usb_gadget/g1/configs/b.1/f1
                echo a600000.dwc3 > /config/usb_gadget/g1/UDC
                sleep 2
            fi
            A=$(getprop init.svc.adbd)
            [ "$A" != "running" ] && echo "guard: adbd=$A -> start" && start adbd 2>/dev/null
            if [ $((n % 5)) -eq 0 ]; then
                echo "guard n=$n cfg=$(getprop sys.usb.config) state=[$(cat /sys/class/udc/$UDC/state 2>/dev/null)] adbd=$(getprop init.svc.adbd)"
            fi
            n=$((n+1))
        done
        dump
    ) &
fi

chmod 666 /dev/qseecom 2>/dev/null
if [ -d /vendor/lib64 ] && [ -x /vendor/bin/qseecomd ]; then
    export LD_LIBRARY_PATH=/vendor/lib64:/system/lib64
    cd /tmp
    nohup /vendor/bin/qseecomd >/tmp/qseecomd.log 2>&1 &
    i=0
    while [ $i -lt 40 ]; do
        [ "$(getprop vendor.sys.listeners.registered)" = "true" ] && break
        sleep 0.25
        i=$((i+1))
    done
    echo "tee_reg=$(getprop vendor.sys.listeners.registered)"
fi

echo "=== usbup v26 end ==="
exit 0