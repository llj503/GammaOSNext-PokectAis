# v46：把 NGP45HT v43 → v44r10 的更新同步到 Pocket AIS

日期：2026-12-14　基线：Pocket AIS v45（2026-11-08） / NGP45HT v44r10（2026-12-04）
设备：Pocket AIS / GammaOS Core 1.4.4（Android 14）/ RK3562 / `22AW6NF5A9`

## 一、同步清单

| NGP45HT 的改动 | 本机处理 | 落点 |
| --- | --- | --- |
| v43r3 补 `/system/bin/zstd`，修「刷机后没有 RetroArch / 7 个 app」 | **移植**（zstd 放 `/vendor/bin`，见第三节） | `image_build/zstd-aarch64-static` |
| v43r3 `⓪a-0` 前台补跑 `setup.sh` + 复查 7 个包 + 缺就删 `/data/setupcompleted` | **移植**，并加「半装自愈」 | `ngp-fixup.sh` ⓪a-0 |
| v43r2 「oneshot 里不能用 `&` 起后台任务」的结论 | **移植**（原 ⓪0b 的 `nohup &` 删除） | `ngp-fixup.sh` |
| v43r4 恢复首次开机欢迎向导（语言 / Wi-Fi / 安装进度） | **移植** | `ngp-fixup.sh --postwizard` + `ngp-fixup.rc` |
| v43r4 `ngp_postwizard` 独立 oneshot 服务 | **移植** | `image_build/ngp-fixup.rc` |
| v43 Vita3K+ / PS Vita 支持 | **不移植**：固件种子 132 MiB 不在任何仓库（GitHub 单文件 100 MB 限制），只装 APK 等于空壳 | — |
| v43r2 Vita3K 首启播种修复 | 不适用（同上） | — |
| v44-minimal（不内置模拟器 / 去 nano） | 不适用：本机是完整版，且无摇杆灯、无 HDMI | — |
| v44 r7 `su` 垫片 | 不移植：本机 `/vendor/bin/su` 是 setuid，实测 App 仍拿不到 `uid 0`，垫片只多一层壳 | — |
| v44 r8 首启默认开 Wi-Fi | 未采用（本次只做核心修复 + 向导） | — |
| v44 r6 摇杆灯 / `JoystickLedPicker` | 不适用：`/sys/class/leds` 只有 `mmc0::` | — |

`apps.list` 里 **Daijisho 一行删除**：v43 起桌面固定 LANGOS，`post_daijisho` 会把
HOME 抢回 Daijishō。新镜像直接写过滤后的列表；已刷 v43/v45 的机器 `/system`
只读改不了，由 `_run_setup()` 在 `/data/ngp/` 生成过滤副本。

## 二、为什么必须修：本机实测取证

刷完 v43/v45 后设备上的真实状态（本次 adb 取证）：

| 检查 | 实测 | 结论 |
| --- | --- | --- |
| `/system/bin/zstd` | 不存在 | `setup.sh` 的 8 个 `.zst` 解包全失败 |
| `retroarch.tar.zst`（357 MB） | `files/` 只有 `retroarch.cfg` + `zh-CN.ttf`，`cores/` 空 | RetroArch 装了但**没有核心**，等于不能玩 |
| `roms.tar.zst`（175 MB） | `/sdcard/ROMs` 空 | 示例 ROM 未解 |
| `/data/setupcompleted` | 存在 | `setup.sh` 无条件写标记 → 永远不重试 |
| v43 的 ⓪0b | `nohup sh setup-restore.sh &` | oneshot 退出时 init 回收进程组，解包被杀 |

即：NGP45HT v43r3 修的那个「7 个 app / RA 空壳」问题，Pocket AIS 上**同样存在**。

## 三、zstd 放 `/vendor/bin` 而不是 `/system/bin`

新镜像仍按 NGP 做法写 `/system/bin/zstd`（`build_v43_pocketais.sh`），但**运行时
OTA 只能改 `/vendor`**：

```
# 实测：/system 带 shared_blocks，内核拒绝 RDWR
EXT4-fs (mmcblk1p4): couldn't mount RDWR because of unsupported optional features (4000)
mount: '/dev/block/by-name/system' is read-only
```

`/vendor/bin` 在 init 与 adb shell 的 `PATH` 里，所以 `setup.sh` 里的裸 `zstd`
能解析到。`ngp-fixup.sh` 的 `_run_setup()` 按 `/system/bin` → `/vendor/bin` →
`/data/ngp/bin` 顺序探测，并把所在目录临时前置到 `PATH`。

## 四、两个把 OTA 打回原形的坑（都实测踩过）

### 1. `/vendor` 空间阈值：`df` 说有空，写入全是 0 字节

`/vendor` 只剩 2.2 MB 时：

```
echo hi > /vendor/zt.txt      # 文件建出来，size=0
cat file > /vendor/bin/t2.sh  # cat: xwrite: No space left on device
truncate -s 8192 /vendor/zt3  # 成功（稀疏文件不分配数据块）
```

ext4 超级块 `s_free_blocks_count=1125`（4.5 MB）与实际分配器不一致 —— 删掉
`/vendor/etc/camera/simhei.ttf`（16.7 MB，本机无摄像头，纯水印字体）后立刻恢复。
已备份到 `/data/ngp/simhei.ttf.bak`；`/vendor/bin/rgp2pad.orig`（2.2 MB 的旧版备份）
同样已删，备份在 `/data/ngp/rgp2pad.orig.bak`。

**OTA 应用器已加尺寸校验**，短写直接失败，不再把 0 字节文件当成功：

```sh
cp -f "$src" "$tmp"
_s1=$(stat -c %s "$src"); _s2=$(stat -c %s "$tmp")
[ "$_s1" = "$_s2" ] || { rm -f "$tmp"; fail "short write: $rel ($_s2/$_s1 bytes)"; }
```

### 2. `manifest.txt` 在 mksh 下解不出字段

```sh
rest=${line#file|}      # mksh：把 "|" 当模式交替，整行被吃掉 → rel/sha 全空
```

OTA 报 `bad sha256 length:`（sha 为空）。改成 `IFS='|' read -r _tag rel mode uid gid sha`。
**NGP45HT 上游的 `ngp-ota.sh` 有同样两处**（第 134 / 238 行），本仓已一并修正。

## 五、改动文件

| 文件 | 改动 |
| --- | --- |
| `image_build/ngp-fixup.sh` | 855 → 1086 行：新增 `--postwizard` 分支、`_WIZARD_ACTIVE` 门控、`_run_setup()`、⓪a-1/⓪a-0 重排、半装自愈；删掉 `nohup &` 补装 |
| `image_build/ngp-fixup.rc` | 新增：`ngp_fixup` + `ngp_postwizard` 两个 oneshot，同一 `boot_completed` 触发 |
| `image_build/apps.list` | 新增：7 个 app，删掉 Daijisho 一行 |
| `image_build/zstd-aarch64-static` | 新增：1,453,152 B，zstd 1.5.7，aarch64 静态（`gcc-aarch64-linux-gnu` + `-static` + strip） |
| `image_build/ngp-ota.sh` | manifest 用 `IFS` 切分；应用前校验短写 |
| `image_build/make_ota_package.sh` | 载荷改为只含 `vendor/*`（`/system` 运行时只读）；zstd → `vendor/bin/zstd` |
| `image_build/build_v43_pocketais.sh` | 注入 zstd（`/system/bin`）、`apps.list`、`ngp-fixup.rc`，并加进校验与 md5 回读 |
| `image_build/deploy-v46-adb.sh` | 新增：不刷卡的 adb 部署（remount → 空间检查 → push → md5 校验） |

指纹：

```
bdbad381abc0eada1eabebfacceec1f8  ngp-fixup.sh        57,591 B
567dadb4e3e70fad64b3a5fd8cf0a265  ngp-ota.sh           9,537 B
f33699ff6d779846e0cb471ad86ef028  ngp-fixup.rc         1,327 B
20037a4d7b34008e45f4ed2962fa1075  zstd-aarch64-static  1,453,152 B
bf744d7ad866caf0674e1875ba52cbff  apps.list            1,392 B
```

## 六、首启流程（v46 之后）

全新刷机（`/data` 空）：

1. `device_provisioned=0` + `/data/setupcompleted` 不存在 → `_WIZARD_ACTIVE=1`；
2. 向导接管 HOME，显示欢迎 → 语言 → Wi-Fi；
3. 用户走完 → `run=1` → init 起 `gammaossetupwizard` 跑 `setup.sh`（装 7 个 app +
   解包约 530 MB），向导显示安装进度；
4. `ngp_postwizard` 等 `ngp_fixup` 退出、等向导完成，把 HOME / `rom_root` 交回
   LANGOS，补 `MANAGE_EXTERNAL_STORAGE`；
5. 向导缺席或卡死：`postwizard` 10 分钟兜底补 provisioning flags，15 分钟兜底补跑
   `setup.sh`。

已用过首启的机器（`/data/setupcompleted` 在）：行为与 v43 一致，`_WIZARD_ACTIVE=0`，
不重装用户卸载的 app，不重解 ROM。

半装自愈：`/data/setupcompleted` 在、但 RetroArch 已装且 `files/cores` 为空 →
删标记、整包重跑，最多 2 次（`/data/ngp/setup-repair.attempts`）。

## 七、真机验证

已做：

| 项 | 结果 |
| --- | --- |
| `sh -n` / `bash -n` | `ngp-fixup.sh`、`ngp-ota.sh`、`make_ota_package.sh`、`build_v43_pocketais.sh` 全通过 |
| zstd 在设备上跑 | `zstd -V` → 1.5.7；`zstd -dc /system/etc/flycast.tar.zst \| tar -t` 正常列目录 |
| OTA 包 | 4 个载荷 sha256 与 manifest 逐项一致；`--dry-run` OK |
| OTA 应用 | `/data/ngp/ota.log` 记录 4 个文件 installed，`STATUS.txt` = applied |
| 脚本落位 | `/vendor/bin/ngp-fixup.sh` md5 `bdbad38…`（与仓库一致）、`ngp-ota.sh` 9,537 B、`ngp-fixup.rc` 1,327 B、`/vendor/bin/zstd` 1,453,152 B |

待验证（部署后最后一次重启时设备掉出 USB，未能取到开机日志）：

```bash
adb shell getprop init.svc.ngp_fixup          # 应为 running / stopped
adb shell cat /data/ngp/setup-status.log      # 期望 OK: apps installed
adb shell ls /sdcard/Android/data/com.retroarch.aarch64/files/cores | wc -l   # 期望 > 0
adb shell ls /sdcard/ROMs | wc -l             # 期望 > 0
adb shell cat /data/ngp/welcome-status.log    # postwizard 记录
```

## 八、已知遗留

1. `/vendor` 的 ext4 空闲块计数与分配器不一致（`df` 4.5 MB 可用但写不进文件）。
   删掉 16.7 MB 的 `camera/simhei.ttf` 后恢复，说明是「极低剩余空间」触发的
   分配失败，不是硬件坏块。彻底修需要离线 `e2fsck -fy`（重刷镜像时顺带做）。
2. 因为 `/system` 运行时只读、`/vendor` 只剩约 19 MB，本机 OTA 只能做**小文件**
   替换；zstd 这类 1.4 MB 的新增文件要么进镜像，要么手工 adb 部署。
3. 向导是否真的显示、手柄能否操作语言 / Wi-Fi 页，需要一次「清数据首启」才能
   确认；本次只在已首启的机器上验证了「不干扰」路径。

## 九、真机复盘（2026-12-15）

### 1. 卡死不是 vendor 坏了

「重启卡 LOGO」的两次取证都指向 `setup.sh` 本身：

| 检查 | 结果 |
| --- | --- |
| `/vendor` `e2fsck -fn` | 干净，无双重分配 |
| 与官方 v45 镜像逐块比对 | 只差 `ngp-fixup.sh` / `ngp-ota.sh` / `zstd` / `ngp-fixup.rc` 四个文件 |
| v46 rc + 脚本单独重启 | `init.svc.ngp_fixup` / `ngp_postwizard` 都起来，trace 完整走完 132 s |
| 跑 `setup.sh` 解 530 MB | 10 分钟以上 adb shell 无响应，load 5.7；`/data` 只涨了 500 MB（= setup.sh 自建的 512 MB swap） |

`setup.sh` 的 512 MB 临时 swap 是给 ~1 GB 机器（TrimUI Brick）设计的。本机 2 GB RAM
不需要它，而在 TF 卡上 `fallocate + swapon` 会把系统拖成十几分钟假死。

`_run_setup()` 现在生成 `/data/ngp/setup.sh` 副本时把 swap 那段改成 `if false; then`，
并用 `nice -n 5` 跑；实测补丁命中（原 536 行 `fallocate` → `if false`）。

### 2. RA 核心到底在哪

一直查错目录了：`retroarch.tar.zst` 解到 **app 私有目录** `/data/data/com.retroarch.aarch64/`
（1.1 GB，含 `cores/` 152 个核心），不是 FUSE 映射 `/sdcard/Android/data/.../files`
（那里只有 `retroarch.cfg` + `zh-CN.ttf`）。半装判据已改成查 `/data/data/com.retroarch.aarch64/cores`。

### 3. 补装策略

| 情况 | 行为 |
| --- | --- |
| `/data/setupcompleted` 不存在（全新刷机 / 用户删了标记） | 照跑 `setup.sh`（`_run_setup`，无 swap） |
| 标记在、但 RA cores 空（半装） | **不自动重跑**；写提示到 `/data/ngp/setup-status.log`，要重跑就 `touch /data/ngp/force-setup-repair` 再重启 |

### 4. 当前真机状态（验证通过）

| 项 | 状态 |
| --- | --- |
| RetroArch 核心 | `/data/data/com.retroarch.aarch64/cores` 152 个 |
| 示例 ROM | `/sdcard/ROMs` 平台目录齐全（3do / adam / amiga …） |
| 7 个 app | 全装，`/data/setupcompleted` 在 |
| 启动链 | `ngp_fixup` + `ngp_postwizard` 正常收尾，HOME = `com.retrofront/.NativeActivity` |
