# SPDX-License-Identifier: GPL-2.0-only
#
# ZX279131（ZTE F7600T / F7610M0 / F7610U）原厂校准数据导入
#
# 原厂把三类数据留在 parameter_tags（mtd3，jffs2）与 wlan（mtd4，jffs2）里：
#   * bob_GN28L9x_gpon.bin  —— 光口 BOSA 校准（PON 收发参数）
#   * paramtag              —— TAGH 标签块，含 0001=MAC、8008=GPON 厂商、8108=GPON SN
#   * caldata               —— MT7916 WiFi 校准（本固件已随 rootfs 打包，见下面的 eeprom 处理）
#
# 本文件被 preinit、board.d、firmware hotplug 和 /usr/sbin/zx-factory-cal 共用。

ZX_CAL_PTAG_MNT=/tmp/ptag_ro
ZX_CAL_BOB_DIR=/lib/firmware/zte
ZX_CAL_EE=/lib/firmware/mediatek/mt7916_eeprom.bin
ZX_CAL_EE_BUNDLE=/usr/share/zte/mt7916_eeprom.bin

zx_cal_mtd_index() {
	local idx

	idx=$(awk -F: '/"parameter[ _-]tags"/{gsub("mtd","",$1);print $1;exit}' \
		/proc/mtd 2>/dev/null)
	echo "$idx"
}

# 挂载 parameter_tags 只读。成功返回 0，并把挂载点放进 ZX_CAL_PTAG。
zx_cal_mount_ptag() {
	local idx mnt

	[ -n "$ZX_CAL_PTAG" ] && [ -d "$ZX_CAL_PTAG" ] && return 0

	idx=$(zx_cal_mtd_index)
	[ -n "$idx" ] || return 1
	[ -b "/dev/mtdblock${idx}" ] || return 1

	mnt="$ZX_CAL_PTAG_MNT"
	mkdir -p "$mnt"
	if mountpoint -q "$mnt" 2>/dev/null; then
		ZX_CAL_PTAG="$mnt"
		return 0
	fi
	mount -t jffs2 -o ro "/dev/mtdblock${idx}" "$mnt" 2>/dev/null || return 1

	ZX_CAL_PTAG="$mnt"
	return 0
}

zx_cal_umount_ptag() {
	[ -n "$ZX_CAL_PTAG" ] || return 0
	umount "$ZX_CAL_PTAG" 2>/dev/null
	ZX_CAL_PTAG=""
}

# 输出 paramtag 的十六进制流：优先取 jffs2 里的文件，挂不上就直读裸 mtd。
zx_cal_paramtag_hex() {
	local idx

	if zx_cal_mount_ptag && [ -f "$ZX_CAL_PTAG/paramtag" ]; then
		hexdump -v -e '1/1 "%02x"' "$ZX_CAL_PTAG/paramtag"
		return 0
	fi

	idx=$(zx_cal_mtd_index)
	[ -n "$idx" ] && [ -r "/dev/mtd${idx}" ] || return 1
	hexdump -v -e '1/1 "%02x"' "/dev/mtd${idx}"
}

# 从 TAGH 标签块里取值。
#   field=mac -> 0001 标签（6 字节，直接就是本机 LAN MAC）
#   field=sn  -> 8008(厂商 4 字符) + 8108(序列号 8 字符)，拼成 ZTEGxxxxxxxx
#
# 不假定 TAGH 在文件里的固定位置（原厂不同批次头部长度不同），而是搜索
# "TAGH" 魔数 + 4 字符分组号，再从该标记后 20 字节开始逐条走标签表。
zx_cal_parse_hex() {
	local field="$1"

	awk -v field="$field" '
	function hbyte(s, p,   a, b) {
		a = index("0123456789abcdef", substr(s, p, 1)) - 1
		b = index("0123456789abcdef", substr(s, p + 1, 1)) - 1
		return (a >= 0 && b >= 0) ? (a * 16 + b) : -1
	}
	function hu16le(s, p,   lo, hi) {
		lo = hbyte(s, p); hi = hbyte(s, p + 2)
		return (lo >= 0 && hi >= 0) ? (lo + hi * 256) : -1
	}
	function hex_ascii(s, p, count,   i, v, out) {
		out = ""
		for (i = 0; i < count; i++) {
			v = hbyte(s, p + i * 2)
			if (v == 0)
				break
			if (v < 32 || v > 126)
				return ""
			out = out sprintf("%c", v)
		}
		return out
	}
	{
		s = tolower($0)
		n = length(s)
		mac = ""
		vid = ""
		sn = ""
		off = 1
		while (1) {
			idx = index(substr(s, off), "54414748")
			if (idx == 0)
				break
			base = off + idx - 1
			pos = base + 40          # 跳过 4B 魔数 + 16B 表头（共 20 字节）
			while (pos + 11 <= n) {
				tag = substr(s, pos, 4)
				if (tag == "ffff" || tag == "8519")
					break
				alen = hu16le(s, pos + 8)
				if (alen < 0 || alen > 256)
					break
				if (tag == "0001" && alen == 6 && pos + 23 <= n && mac == "")
					mac = substr(s, pos+12, 2) ":" substr(s, pos+14, 2) ":" \
					      substr(s, pos+16, 2) ":" substr(s, pos+18, 2) ":" \
					      substr(s, pos+20, 2) ":" substr(s, pos+22, 2)
				else if (tag == "8008" && alen == 4 && pos + 19 <= n && vid == "")
					vid = hex_ascii(s, pos + 12, 4)
				else if (tag == "8108" && alen == 8 && pos + 27 <= n && sn == "")
					sn = hex_ascii(s, pos + 12, 8)
				step = int((6 + alen + 3) / 4) * 4
				if (step <= 0)
					break
				pos += step * 2
			}
			off = base + 8
		}
		if (field == "mac" && mac != "")
			print mac
		else if (field == "sn" && sn != "") {
			if (vid == "")
				vid = "ZTEG"
			if (vid ~ /^[A-Za-z0-9]{4}$/ && sn ~ /^[0-9A-Fa-f]{8}$/)
				print vid toupper(sn)
		}
	}'
}

zx_cal_read_mac() {
	local hex

	hex=$(zx_cal_paramtag_hex 2>/dev/null) || return 1
	[ -n "$hex" ] || return 1
	printf '%s\n' "$hex" | zx_cal_parse_hex mac
}

zx_cal_read_gpon_sn() {
	local hex

	hex=$(zx_cal_paramtag_hex 2>/dev/null) || return 1
	[ -n "$hex" ] || return 1
	printf '%s\n' "$hex" | zx_cal_parse_hex sn
}

# 把原厂 BOB 校准文件搬到 /lib/firmware/zte/（只搬一次，已存在且非空就跳过）
zx_cal_import_bob() {
	local f n=0

	zx_cal_mount_ptag || return 1
	mkdir -p "$ZX_CAL_BOB_DIR"

	for f in "$ZX_CAL_PTAG"/bob_*.bin "$ZX_CAL_PTAG"/*_gpon.bin \
		 "$ZX_CAL_PTAG"/*gpon*.bin; do
		[ -s "$f" ] || continue
		cp -f "$f" "$ZX_CAL_BOB_DIR/$(basename "$f")" 2>/dev/null || continue
		chmod 0644 "$ZX_CAL_BOB_DIR/$(basename "$f")"
		n=$((n + 1))
	done

	[ "$n" -gt 0 ] && return 0
	return 1
}

# 回写 MT7916 eeprom 里的 MAC 字段：
#   0x04 = band0（5G）MAC = LAN MAC + 2
#   0x0a = band1（2G）MAC = LAN MAC + 3
# mt76 在 mt7915_eeprom_init()/mt7915_init_phy() 里分别读 0x4 与 0xa；
# 0xa 无效时它才退回用 0x4 派生，所以两个都要写。
zx_cal_patch_eeprom() {
	local lan_mac="$1" target="${2:-$ZX_CAL_EE}" mac b

	[ -n "$lan_mac" ] || return 1

	if [ ! -s "$target" ] && [ -s "$ZX_CAL_EE_BUNDLE" ]; then
		mkdir -p "$(dirname "$target")"
		cp -f "$ZX_CAL_EE_BUNDLE" "$target" || return 1
		chmod 0644 "$target"
	fi
	[ -s "$target" ] || return 1

	mac=$(macaddr_add "$lan_mac" 2)
	if [ -n "$mac" ]; then
		IFS=: read -r b0 b1 b2 b3 b4 b5 <<EOF
$mac
EOF
		printf "\\x$b0\\x$b1\\x$b2\\x$b3\\x$b4\\x$b5" | \
			dd of="$target" bs=1 seek=4 conv=notrunc 2>/dev/null
	fi

	mac=$(macaddr_add "$lan_mac" 3)
	if [ -n "$mac" ]; then
		IFS=: read -r b0 b1 b2 b3 b4 b5 <<EOF
$mac
EOF
		printf "\\x$b0\\x$b1\\x$b2\\x$b3\\x$b4\\x$b5" | \
			dd of="$target" bs=1 seek=10 conv=notrunc 2>/dev/null
	fi

	return 0
}

# 完整导入：BOB 校准 + GPON SN + MAC 回写
zx_cal_import_all() {
	local lan_mac sn rc=1

	lan_mac=$(zx_cal_read_mac)
	sn=$(zx_cal_read_gpon_sn)

	if zx_cal_import_bob; then
		rc=0
	fi

	if [ -n "$sn" ]; then
		mkdir -p /tmp/sysinfo
		printf '%s\n' "$sn" > /tmp/sysinfo/gpon_sn
		rc=0
	fi

	if [ -n "$lan_mac" ]; then
		mkdir -p /tmp/sysinfo
		printf '%s\n' "$lan_mac" > /tmp/sysinfo/lan_mac
		zx_cal_patch_eeprom "$lan_mac" && rc=0
	fi

	zx_cal_umount_ptag
	return $rc
}
