# F7600T flash 布局（单一 UBI 池）

## 1. 目标布局

| # | 分区 | 起始 | 大小 | 用途 |
|---|---|---|---|---|
| 0 | bootrom | 0x00000000 | 128 KiB | 原厂只读 |
| 1 | u-boot | 0x00020000 | 1.875 MiB | 引导 |
| 2 | others | 0x00200000 | 2 MiB | 原厂 |
| 3 | parameter_tags | 0x00400000 | 2 MiB | 原厂 PON 校准 |
| 4 | wlan | 0x00600000 | 2 MiB | 原厂 caldata |
| 5 | usercfg | 0x00800000 | 8 MiB | 原厂配置，不动 |
| 6 | framework | 0x01000000 | 16 MiB | **BootWeb 保留槽，升级永不擦写** |
| 7 | framework1 | 0x02000000 | 16 MiB | kernel 裸 FIT（U-Boot 无 ubi 命令，只能裸放） |
| 8 | ubi | 0x03000000 | 208 MiB | 卷 `rootfs`(vol0, squashfs 静态) + `rootfs_data`(vol1, ubifs `-m`) |

合并来源：dbus 6 + kernel1 8 + rootfs1 30 + kernel2 8 + rootfs2 30 + plugin_data 126 = 208 MiB，
终点 0x03000000 + 0x0D000000 = 0x10000000，正好到 256 MiB 片尾。

UBI 参数：PEB 128 KiB（`-p 0x20000`）、页 2048（`-m 2048`）、VID 2048（`-s 2048`）、
`mkfs.ubifs -e 126976`（= 131072 − 2×2048）。

内核启动参数：

```
console=ttyAMA0,115200n8 earlycon=zteuart,mmio32,0x10d0d000 \
ubi.mtd=ubi ubi.block=0,rootfs root=/dev/ubiblock0_0 rootfstype=squashfs rootwait
```

`ubiblock0_0` 依赖**卷序固定**：`rootfs` 必须是 vol0。ubinize 顺序由
`scripts/ubinize-image.sh` 固定生成（无 kernel 卷时 rootfs=0、rootfs_data=1）。

## 2. 旧布局 → 新布局：**不能靠 sysupgrade 自动迁移**

升级脚本用的是**当前正在运行的那套固件的** `platform.sh`。旧系统的 `platform.sh`
仍然把 kernel 写到 0x03600000、rootfs 写到 0x03E00000，刷完新镜像后：
新内核却要从 0x02000000 读、根在 UBI → 起不来（可用 BootWeb 救，但等于白刷）。

所以**第一次迁移必须手工/内存启动一次**，之后日常升级才走 sysupgrade。

### 2.1 先备份（不可逆操作前必做）

```sh
# 旧系统里，或内存启动的 initramfs 里；分区编号按名字查，别写死
for n in dbus kernel1 rootfs1 kernel2 rootfs2 plugin_data framework1; do
  i=$(awk -v n="\"$n\"" '$4==n{x=$1;gsub("[a-z:]","",x);print x;exit}' /proc/mtd)
  [ -n "$i" ] && nanddump -f /tmp/backup-$n.bin /dev/mtd$i
done
fw_printenv > /tmp/env-backup.txt
```

上面 7 份文件合起来就是 0x03000000–0x10000000 整段 208 MiB 加 framework1。

把备份拷到外部存储。framework（BootWeb）已有单独备份流程，保持不动。

### 2.2 推荐路径：U-Boot 提示符下一次性落盘

本仓库目前不产 initramfs 镜像（`IMAGES := sysupgrade.bin factory-ubi.bin`），
所以迁移放在 U-Boot 阶段做最稳——这里串口可用、`nand erase/write` 也都有。

从 `sysupgrade.bin` 里解包取 kernel（`tar tf` → `sysupgrade-*/kernel`），
和 `factory-ubi.bin` 一起放到 tftp 服务器。**每次 tftp 前先 ping 通**：

```
ping 192.168.1.204
tftp 0x82000000 kernel                 ; filesize 记下来，约 0x492...（FIT）
tftp 0x84000000 factory-ubi.bin        ; 约 40–60 MiB，RAM 够放
```

`0x82000000 + 208MiB = 0x8F000000`，512 MiB 内存内不会撞到别的东西，但两个文件
不能同时落在 0x82000000，所以 kernel 用 0x82000000、factory 用 0x84000000。

落盘（擦除长度都按 128 KiB 块对齐）：

```
nand erase 0x02000000 0x00600000
nand write 0x82000000 0x02000000 <kernel 的 filesize>

nand erase 0x03000000 0x0D000000
nand write 0x84000000 0x03000000 <factory-ubi.bin 的 filesize>
```

整段先 `nand erase` 是为了把旧 rootfs1/kernel2/plugin_data 的残留清成 0xFF：
UBI attach 遇到全 0xFF 的块会当成新块自己补 EC 头，遇到旧数据的垃圾 EC 头则会报
告警、扫得更慢。`factory-ubi.bin` 里的 `rootfs_data` 是 `autoresize` 空卷，
首启由 `75_ubi_rootfs_data` 给卷做 `mkfs.ubifs`。

> 若只想先用 sysupgrade 试，记住**不行**：跑的是旧 `platform.sh`，写的是旧偏移。

### 2.3 env

```
setenv boot_a 'nand read 0x88000000 0x2000000 0x600000; setenv bootargs ${bootargs_a}; bootm 0x88000000'
setenv bootargs_a 'console=ttyAMA0,115200n8 earlycon=zteuart,mmio32,0x10d0d000 ubi.mtd=ubi ubi.block=0,rootfs root=/dev/ubiblock0_0 rootfstype=squashfs rootwait'
setenv boot_b                                  # 原 boot_b 指向 rootfs2，已不存在，必须删
setenv bootcmd_orig 'run boot_a'
saveenv
```

装了 BootWeb 的机器，`bootcmd` 保持“先起 bootweb、失败再 `run bootcmd_orig`”：

```
setenv bootcmd 'nand read 0x8e000000 0x1000000 0x40000; bootm 0x8e000000; run bootcmd_orig'
```

⚠️ BootWeb 的交接逻辑把 `root=/dev/mtdblock12` 写死在镜像里，根改成 UBI 之后
**从网页台“重启进系统”会挂不上根**。要把 bootweb 镜像里那段参数字符串改成
UBI 版本（等长替换），或让交接改读 env 的 `bootargs`。这一步未在本次提交里改。

## 3. 之后的日常升级

新固件的 `platform.sh` 已改成走 OpenWrt 标准 `nand_upgrade_tar()`：

- `CI_KERNPART=framework1` → kernel 走裸 mtd 擦写（`mtd write`）
- `CI_UBIPART=ubi`、`CI_ROOTPART=rootfs` → rootfs 走 `ubiupdatevol`
- `rootfs_data` 由 `nand_upgrade_prepare_ubi` 重建，配置通过 `/tmp/sysupgrade.tgz` 回灌
- **framework 槽不在任何写入路径里**，升级失败仍可按 reset 进 BootWeb

## 4. 验证清单（刷完首次启动）

```sh
cat /proc/mtd                     # 应只有 bootrom..framework1 + ubi
cat /proc/cmdline                 # 含 ubi.mtd=ubi ubi.block=0,rootfs root=/dev/ubiblock0_0
mount | grep ' / '                # /dev/ubiblock0_0 ... squashfs ro
mount | grep overlay              # ubifs, /dev/ubi0_1
ubinfo -a | grep -E "Name|Type|Size"   # rootfs(static) / rootfs_data(dynamic)
dmesg | grep -i ubi               # attach 与 ubiblock 创建无报错
```

## 5. 回退

- 回旧布局：把 2.1 的备份按原偏移写回（kernel1 0x03600000 / rootfs1 0x03E00000 / 原
  plugin_data 区），并把 env 恢复成 `boot_a` 读 0x3600000、`bootargs` 用 `/dev/mtdblock10`。
- 起不来：U-Boot 阶段 tftp 重刷 kernel + `factory-ubi.bin`（2.2），或按 reset 进 BootWeb。
