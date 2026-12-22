RAMFS_COPY_BIN='nandwrite flash_erase tar dd awk sed grep'

platform_check_image() {
	[ "$#" -gt 1 ] && return 1
	[ -f "$1" ] || { echo "image file not found"; return 1; }
	return 0
}

platform_do_upgrade() {
	local tar_file="$1"
	local dir="/tmp/sysupgrade-unpack"
	local sub kernel_mtd rootfs_mtd d

	rm -rf "$dir"
	mkdir -p "$dir"
	tar -xf "$tar_file" -C "$dir" || { echo "unpack failed"; return 1; }

	# ramdisk 阶段 PATH 里没有 head，不能用 ls | head，改用 shell 循环
	sub=""
	for d in "$dir"/sysupgrade-*; do
		if [ -d "$d" ]; then
			sub="$d"
			break
		fi
	done
	[ -n "$sub" ] || { echo "no sysupgrade dir in image"; return 1; }
	[ -f "$sub/kernel" ] || { echo "no kernel in image"; return 1; }
	[ -f "$sub/root" ] || { echo "no root in image"; return 1; }

	kernel_mtd=$(find_mtd_index kernel1)
	rootfs_mtd=$(find_mtd_index rootfs1)
	[ -n "$kernel_mtd" ] && [ -n "$rootfs_mtd" ] || { echo "mtd partitions not found"; return 1; }

	echo "writing rootfs1 (/dev/mtd$rootfs_mtd)"
	flash_erase /dev/mtd$rootfs_mtd 0 0 || { echo "erase rootfs1 failed"; return 1; }
	nandwrite -p /dev/mtd$rootfs_mtd "$sub/root" || { echo "write rootfs1 failed"; return 1; }

	echo "writing kernel1 (/dev/mtd$kernel_mtd)"
	flash_erase /dev/mtd$kernel_mtd 0 0 || { echo "erase kernel1 failed"; return 1; }
	nandwrite -p /dev/mtd$kernel_mtd "$sub/kernel" || { echo "write kernel1 failed"; return 1; }

	rm -rf "$dir"
	echo "upgrade written"
}
