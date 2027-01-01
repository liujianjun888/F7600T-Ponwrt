#!/bin/sh
# F7600T 新 flash 布局（单一 UBI 池）：
#
#   bootrom/u-boot/others/parameter_tags/wlan/usercfg  不变（原厂校准/参数，绝不碰）
#   framework   0x01000000 16 MiB   BootWeb 保留槽，升级流程永不擦写
#   framework1  0x02000000 16 MiB   kernel 裸 FIT 槽（U-Boot 无 ubi 命令，内核只能裸放）
#   ubi         0x03000000 208 MiB  卷 rootfs(vol0, squashfs 静态) + rootfs_data(vol1, ubifs -m)
#
# 升级只写 framework1 与 ubi 里的两个卷；rootfs_data 由 nand_upgrade_prepare_ubi
# 重建，用户配置靠 /tmp/sysupgrade.tgz 在 nand_do_upgrade_success 里回灌。
# BootWeb 槽在整个流程里完全不动，所以升级失败也能按 reset 进网页台救。
#
# 与旧实现的区别：不再按 mtd 名 kernel1/rootfs1 裸写，改为走 OpenWrt 标准
# nand_upgrade_tar()（kernel 走 CI_KERNPART 的裸 mtd，rootfs 走 CI_ROOTPART 卷）。

RAMFS_COPY_BIN='nandwrite flash_erase tar dd awk sed grep mtd ubiformat ubiattach ubidetach ubimkvol ubirmvol ubiupdatevol ubinfo'
RAMFS_COPY_DATA='/lib/upgrade/nand.sh'

. /lib/upgrade/nand.sh

CI_KERNPART="framework1"
CI_UBIPART="ubi"
CI_ROOTPART="rootfs"

platform_check_image() {
	local tar_file="$1"
	local sub=""
	local d

	[ "$#" -gt 1 ] && return 1
	[ -f "$tar_file" ] || { echo "image file not found"; return 1; }

	# ramdisk 阶段 PATH 里没有 head，用 shell 循环取第一个 sysupgrade-* 目录
	for d in $(tar tf "$tar_file" 2>/dev/null | sed -n 's#^\(sysupgrade-[^/]*\)/$#\1#p'); do
		sub="$d"
		break
	done
	[ -n "$sub" ] || { echo "no sysupgrade dir in image"; return 1; }

	tar tf "$tar_file" 2>/dev/null | grep -q "^$sub/kernel$" || { echo "no kernel in image"; return 1; }
	tar tf "$tar_file" 2>/dev/null | grep -q "^$sub/root$" || { echo "no root in image"; return 1; }

	return 0
}

platform_do_upgrade() {
	nand_do_upgrade "$1"
}
