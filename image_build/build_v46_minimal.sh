#!/bin/bash
# Pocket AIS 纯净版（v46-minimal）：去掉手柄拼音 + 全部内置模拟器。
#
#   ./build_v46_minimal.sh <v46.img> <out.img>
#
# 在 v46 镜像上做**删除 + 覆盖**，不动 GPT、不动 p1/p2/p6..p9：
#   p3  删 /azahar（3DS core 38MB，开机不会再复制到 /data）
#   p4  删模拟器/IME/nano 全家 + 首启 zst 载荷；apps.list 缩到 MiXplorer+Aurora；
#       ngp-fixup.sh 的 _APPS7 同步缩（不缩会每次开机删 setupcompleted 重跑）
#   p5  不动（模拟器本来就不在这）
# 收尾：e2fsck + 空闲块清零（否则 xz 压不动），再回写。
#
# 保留：LANGOS 桌面、MiXplorer、Aurora Store、WiFi/音频/显示修复、本地 OTA、
#      欢迎向导（v43r4 链路）。手柄输入回落 AOSP leanback。
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
IB="$ROOT/image_build"
PY=python3

BASE=${1:?base v46 image}
OUT=${2:?output image}
[ -s "$BASE" ] || { echo "no such image: $BASE" >&2; exit 1; }
[ "$BASE" != "$OUT" ] || { echo "in-place build not supported" >&2; exit 1; }

cp --sparse=always "$BASE" "$OUT"

p_start() { sgdisk -i "$1" "$OUT" | awk -F': *' '/First sector/ {print $2}' | awk '{print $1}'; }
p_end()   { sgdisk -i "$1" "$OUT" | awk -F': *' '/Last sector/  {print $2}' | awk '{print $1}'; }
ss=$(sgdisk -p "$OUT" | sed -n 's/^Sector size (logical): *\([0-9][0-9]*\).*/\1/p' | head -1)

P3_OFF=$(( $(p_start 3) * ss )); P3_SEC=$(( $(p_end 3) - $(p_start 3) + 1 ))
P4_OFF=$(( $(p_start 4) * ss )); P4_SEC=$(( $(p_end 4) - $(p_start 4) + 1 ))
echo "offsets: p3=$P3_OFF p4=$P4_OFF  sector=$ss"

# ---------- p3: 删 3DS core ----------
if command -v mdel >/dev/null 2>&1; then
    for f in libazahar-nano-core.so libhook_impl.so libmain_hook.so libfile_redirect_hook.so libgsl_alloc_hook.so; do
        mdel -i "$OUT@@$P3_OFF" "::/azahar/$f" 2>/dev/null || true
    done
    echo "p3: azahar core removed"
else
    echo "WARN: mtools not installed, p3/azahar kept" >&2
fi

# ---------- p4: 抽出来改 ----------
P4_TMP="$OUT.p4.img"
trap 'rm -f "$P4_TMP"' EXIT
dd if="$OUT" of="$P4_TMP" bs=1M skip=$((P4_OFF / 1048576)) \
   count=$((P4_SEC / 2048 + 1)) conv=sparse status=none
truncate -s $((P4_SEC * ss)) "$P4_TMP"

# 1) 删模拟器 / IME / nano
$PY "$IB/minimal_strip.py" "$P4_TMP" --delete \
    /system/app/NgpIme \
    /system/app/AzaharSf \
    /system/app/DrasticSf \
    /system/etc/ngp/emulators \
    /system/etc/ngp/azahar \
    /system/etc/azahar-nano \
    /system/etc/daijisho \
    /system/etc/daijisho.tar.zst \
    /system/etc/drastic-nano \
    /system/etc/drastic.tar.zst \
    /system/etc/drastic_r2.6.0.4a.apk \
    /system/etc/flycast-release.apk \
    /system/etc/flycast.tar.zst \
    /system/etc/gammaos-nano \
    /system/etc/mupen64plusae.tar.zst \
    /system/etc/mupen64plusae_3.0.335.apk \
    /system/etc/nano_esde_assets \
    /system/etc/nano_esde_themes \
    /system/etc/nano_xmb \
    /system/etc/ppsspp.tar.zst \
    /system/etc/ppsspp_1.20.3.apk \
    /system/etc/retroarch.tar.zst \
    /system/etc/retroarch_aarch64.apk \
    /system/etc/RetroArch_aarch64.apk \
    /system/etc/roms.tar.zst \
    /system/bin/gammaos-nano \
    /system/bin/nano_shaderc \
    /system/bin/nano-ce-unlock.sh \
    /system/bin/nano-pmdown.sh \
    /system/bin/nano_cache.sh \
    /system/bin/drastic-nano \
    /system/bin/azahar-nano \
    /system/bin/azahar-nano-setup.sh \
    /system/bin/azahar-seed-daijisho.sh \
    /system/etc/init/drastic-nano.rc \
    /system/etc/init/gammaos-nano.rc \
    /system/etc/init/azahar-nano.rc

# 2) 覆盖 apps.list（只留工具）；_APPS7 在 fixup 里同步缩（见下，fixup 在 p5）
grep -v '^Daijisho|' "$IB/apps.list" \
  | grep -vE 'RetroArch\||PPSSPP\||DraStic\||Flycast\||M64Plus' \
  > "$OUT.apps.list"
sed -e 's|^_APPS7=.*|_APPS7="com.mixplorer com.aurora.store"|' \
    "$IB/ngp-fixup.sh" > "$OUT.fixup.sh"
/bin/sh -n "$OUT.fixup.sh"
$PY "$IB/minimal_strip.py" "$P4_TMP" --write \
    "$OUT.apps.list:/system/etc/gammaos/apps.list:0100644:0:0"

# 3) p5：覆盖 ngp-fixup.sh（_APPS7 缩到 2 个工具包）
P5_TMP="$OUT.p5.img"
P5_OFF=$(( $(p_start 5) * ss )); P5_SEC=$(( $(p_end 5) - $(p_start 5) + 1 ))
dd if="$OUT" of="$P5_TMP" bs=1M skip=$((P5_OFF / 1048576)) \
   count=$((P5_SEC / 2048 + 1)) conv=sparse status=none
truncate -s $((P5_SEC * ss)) "$P5_TMP"
$PY "$IB/minimal_strip.py" "$P5_TMP" --write \
    "$OUT.fixup.sh:/bin/ngp-fixup.sh:0100755:0:2000"

# 4) 清零空闲块 + fsck
$PY "$IB/minimal_strip.py" "$P4_TMP" --zero
$PY "$IB/minimal_strip.py" "$P5_TMP" --zero
e2fsck -fy "$P4_TMP" >/dev/null 2>&1 || [ $? -le 1 ]
e2fsck -fy "$P5_TMP" >/dev/null 2>&1 || [ $? -le 1 ]

# 5) 回写
dd if="$P4_TMP" of="$OUT" bs=1M seek=$((P4_OFF / 1048576)) conv=notrunc status=none
dd if="$P5_TMP" of="$OUT" bs=1M seek=$((P5_OFF / 1048576)) conv=notrunc status=none
rm -f "$P4_TMP" "$P5_TMP" "$OUT.apps.list" "$OUT.fixup.sh"
trap - EXIT

echo "== verify =="
debugfs -R "stat /system/app/NgpIme" "$OUT?offset=$P4_OFF" 2>/dev/null | head -1
debugfs -R "stat /system/etc/retroarch.tar.zst" "$OUT?offset=$P4_OFF" 2>/dev/null | head -1
debugfs -R "stat /system/etc/gammaos/apps.list" "$OUT?offset=$P4_OFF" 2>/dev/null | grep -E "Size|Mode"
debugfs -R "stats" "$OUT?offset=$P4_OFF" 2>/dev/null | grep -E "Block count|Free blocks"
sgdisk -v "$OUT" | tail -2
echo "== sha256 =="
sha256sum "$OUT"
