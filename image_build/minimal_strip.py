#!/usr/bin/env python3
"""ext4 离线瘦身工具：递归删、写文件、清零空闲块。

只处理**未挂载**的独立 ext4 镜像文件（从整卡镜像里 dd 出来的 p4/p5），
不碰 GPT、不碰其它分区。用法：

    minimal_strip.py IMG --delete /system/app/NgpIme ... [--zero]
    minimal_strip.py IMG --write SRC:DST:MODE:UID:GID ...
    minimal_strip.py IMG --zero

--zero 会把所有空闲数据块写成 0，否则删掉的 1GB 载荷字节还躺在空闲块里，
xz 压不动（实测 NGP45HT v44-minimal：清零前 xz 只小 22KB，清零后 1.90GiB→827MiB）。
"""
import os
import struct
import subprocess
import sys

BLK = 4096


def debugfs(img, cmds):
    """跑一批 debugfs -w 命令，返回 stdout。"""
    p = subprocess.run(
        ["debugfs", "-w", "-f", "/dev/stdin", img],
        input="\n".join(cmds) + "\n",
        capture_output=True, text=True,
    )
    return p.stdout, p.stderr


def ls(img, path):
    out, _ = debugfs(img, [f"ls -p {path}"])
    entries = []
    for line in out.splitlines():
        parts = line.strip().split("/")
        # /inode/mode/uid/gid/name/  (目录末尾多一个 /)
        if len(parts) < 6 or not parts[1].isdigit():
            continue
        name = parts[5]
        if name in (".", "..", ""):
            continue
        isdir = line.rstrip().endswith("//")
        entries.append((name, isdir))
    return entries


def walk_del(img, path):
    """收集 path 下所有文件（自底向上），再统一 rm。"""
    files, dirs = [], []

    def rec(p):
        try:
            ents = ls(img, p)
        except Exception:
            return
        for name, isdir in ents:
            child = f"{p}/{name}"
            if isdir:
                rec(child)
                dirs.append(child)
            else:
                files.append(child)

    rec(path)
    return files, dirs


def delete(img, paths):
    cmds = []
    for p in paths:
        files, dirs = walk_del(img, p)
        # 先删所有文件，再按后序（子目录在前）rmdir
        for f in files:
            cmds.append(f"rm {f}")
        for d in dirs:
            cmds.append(f"rmdir {d}")
        # 顶层：目录用 rmdir、文件用 rm；不确定就都试一次
        cmds.append(f"rmdir {p}")
        cmds.append(f"rm {p}")
        print(f"  del {p}: {len(files)} files, {len(dirs)} dirs")
    if cmds:
        # debugfs 的 rm 在目标不存在时会告警但不中断，这里分批跑
        for i in range(0, len(cmds), 200):
            debugfs(img, cmds[i:i + 200])


def write_file(img, src, dst, mode, uid, gid):
    debugfs(img, [
        f"rm {dst}",
        f"write {src} {dst}",
        f"sif {dst} mode {mode}",
        f"sif {dst} uid {uid}",
        f"sif {dst} gid {gid}",
    ])
    print(f"  write {dst} <- {src}")


def zero_free(img):
    """按块位图把空闲数据块写 0。"""
    with open(img, "r+b") as f:
        f.seek(1024)
        sb = f.read(1024)
        log_bs = struct.unpack_from("<I", sb, 0x18)[0]
        block_size = 1024 << log_bs
        blocks_per_group = struct.unpack_from("<I", sb, 0x20)[0]
        blocks_count = struct.unpack_from("<I", sb, 0x04)[0]
        first_data = struct.unpack_from("<I", sb, 0x14)[0]
        inodes_per_group = struct.unpack_from("<I", sb, 0x28)[0]
        desc_size = struct.unpack_from("<H", sb, 0xFE)[0] or 32
        incompat = struct.unpack_from("<I", sb, 0x60)[0]
        if incompat & 0x80:  # EXT4_FEATURE_INCOMPAT_64BIT
            desc_size = struct.unpack_from("<H", sb, 0xFE)[0] or 64
        ngroups = (blocks_count + blocks_per_group - 1) // blocks_per_group
        print(f"  fs: {blocks_count} blocks x {block_size}B, {ngroups} groups")

        zeroed = 0
        gdt_block = first_data + 1
        f.seek(gdt_block * block_size)
        gdt = f.read(ngroups * desc_size)
        for g in range(ngroups):
            gd = gdt[g * desc_size:(g + 1) * desc_size]
            bmp_blk = struct.unpack_from("<I", gd, 0x00)[0]
            f.seek(bmp_blk * block_size)
            bitmap = f.read(block_size)
            start = g * blocks_per_group
            n = min(blocks_per_group, blocks_count - start)
            for i in range(n):
                if bitmap[i >> 3] & (1 << (i & 7)):
                    continue  # 已分配
                blk = start + i
                f.seek(blk * block_size)
                f.write(b"\0" * block_size)
                zeroed += 1
        f.flush()
        os.fsync(f.fileno())
        print(f"  zeroed {zeroed} free blocks ({zeroed * block_size // (1024 * 1024)} MiB)")


def main():
    img = sys.argv[1]
    args = sys.argv[2:]
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--delete":
            j = i + 1
            paths = []
            while j < len(args) and not args[j].startswith("--"):
                paths.append(args[j]); j += 1
            delete(img, paths)
            i = j
        elif a == "--write":
            j = i + 1
            while j < len(args) and not args[j].startswith("--"):
                src, dst, mode, uid, gid = args[j].split(":")
                write_file(img, src, dst, mode, uid, gid)
                j += 1
            i = j
        elif a == "--zero":
            zero_free(img)
            i += 1
        else:
            print(f"unknown arg {a}", file=sys.stderr)
            sys.exit(2)


if __name__ == "__main__":
    main()
