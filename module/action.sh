#!/system/bin/sh
# 一键进 TWRP v1.1
# 自包含：优先用模块目录里的 twrp.img，缺失才回退到 /data/local/bootsw/twrp.img
# 全链路校验：写入前验镜像 SHA256 -> 备份当前 boot_a -> 写入 -> 回读比对 -> 一致才重启

MODDIR=/data/adb/modules/twrp_switch
IMG=$MODDIR/twrp.img
[ -f "$IMG" ] || IMG=/data/local/bootsw/twrp.img
[ -f "$IMG" ] || { echo "缺少镜像: $IMG"; exit 1; }

WANT=bc0dcaf260670d476dc01fc6f59fa8586fa9d7f93b6f701c70f07ad7c6bf680c

echo "校验镜像 ..."
GOT=$(sha256sum "$IMG" 2>/dev/null | cut -d' ' -f1)
if [ "$GOT" != "$WANT" ]; then
    echo "镜像校验失败，已中止"
    echo "期望 $WANT"
    echo "实际 $GOT"
    exit 1
fi

echo "备份当前 boot_a ..."
dd if=/dev/block/by-name/boot_a of=/data/local/bootsw/boot_a_before.img bs=1M 2>&1 | tail -n1
sync

echo "写入 boot_a <- TWRP v26 ..."
dd if=$IMG of=/dev/block/by-name/boot_a bs=1M 2>&1 | tail -n1
sync

echo "回读比对 ..."
GOT2=$(dd if=/dev/block/by-name/boot_a bs=1M 2>/dev/null | sha256sum | cut -d' ' -f1)
if [ "$GOT2" != "$WANT" ]; then
    echo "回读不一致，正在还原原 boot_a"
    echo "实际 $GOT2"
    dd if=/data/local/bootsw/boot_a_before.img of=/dev/block/by-name/boot_a bs=1M 2>&1 | tail -n1
    sync
    echo "已还原，未重启"
    exit 1
fi

echo "全部校验通过，3 秒后重启进入 TWRP"
sleep 3
reboot