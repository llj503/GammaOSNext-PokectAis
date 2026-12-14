#!/bin/bash
# 不刷卡把 v46 的四个文件推到已连接的 Pocket AIS（adb root 必需）。
#
#   ./deploy-v46-adb.sh [--reboot]
#
# 为什么需要这个脚本而不是走 OTA：
#   * /system 带 shared_blocks，运行时不能 remount rw，OTA 只能写 /vendor；
#   * /vendor 只剩几 MB，新增 1.4 MB 的 zstd 需要先确认空间真的可写 ——
#     ext4 在这里有个坑：df 报有空间，写文件却是 0 字节（ENOSPC）。
#     所以脚本会先写一个 64 KiB 测试文件并核对大小，失败就直接停。
#
# 只动 /vendor 里的 4 个文件，不碰 /data 与 /sdcard。
set -euo pipefail
IB=$(cd "$(dirname "$0")" && pwd)
REBOOT=0
[ "${1:-}" = "--reboot" ] && REBOOT=1

FILES="ngp-fixup.sh ngp-ota.sh ngp-fixup.rc zstd-aarch64-static"
declare -A DEST=(
    [ngp-fixup.sh]=/vendor/bin/ngp-fixup.sh
    [ngp-ota.sh]=/vendor/bin/ngp-ota.sh
    [ngp-fixup.rc]=/vendor/etc/init/ngp-fixup.rc
    [zstd-aarch64-static]=/vendor/bin/zstd
)
declare -A MODE=(
    [ngp-fixup.sh]=0755
    [ngp-ota.sh]=0755
    [ngp-fixup.rc]=0644
    [zstd-aarch64-static]=0755
)

need=0
for f in $FILES; do
    [ -s "$IB/$f" ] || { echo "missing payload: $IB/$f" >&2; exit 1; }
    need=$((need + $(stat -c %s "$IB/$f")))
done
echo "payload: $((need / 1024)) KiB"

adb wait-for-device
adb root >/dev/null 2>&1 || true
sleep 2
[ "$(adb shell id -u | tr -d '\r')" = "0" ] || { echo "adb is not root" >&2; exit 1; }

adb shell 'mount -o rw,remount /vendor' >/dev/null 2>&1 || true
mount_line=$(adb shell 'grep " /vendor " /proc/mounts' | tr -d '\r')
case "$mount_line" in
    *" rw,"*) ;;
    *) echo "cannot remount /vendor rw: $mount_line" >&2; exit 1 ;;
esac

# ext4 低空间陷阱：写 64 KiB 并核对大小，别信 df。
adb shell 'dd if=/dev/zero of=/vendor/.ngp-wtest bs=1024 count=64 2>/dev/null; stat -c %s /vendor/.ngp-wtest 2>/dev/null; rm -f /vendor/.ngp-wtest' \
    | tr -d '\r' | grep -qx 65536 || {
        echo "/vendor cannot allocate data blocks (df may still show free space)." >&2
        echo "free some space first, e.g. /vendor/etc/camera/simhei.ttf (16.7 MB, camera watermark font)" >&2
        exit 1
    }

for f in $FILES; do
    dst=${DEST[$f]}
    adb push "$IB/$f" "$dst" >/dev/null
    adb shell "chmod ${MODE[$f]} '$dst'; chown 0:2000 '$dst' 2>/dev/null || chown 0:0 '$dst'" >/dev/null
    want=$(md5sum "$IB/$f" | awk '{print $1}')
    got=$(adb shell "md5sum '$dst'" | awk '{print $1}' | tr -d '\r')
    [ "$want" = "$got" ] || { echo "md5 mismatch: $dst ($got != $want)" >&2; exit 1; }
    printf '%-40s %10s bytes  md5 %s\n' "$dst" "$(stat -c %s "$IB/$f")" "$got"
done

adb shell sync
echo "deployed. reboot to activate: adb reboot"
[ "$REBOOT" = 1 ] && adb reboot
