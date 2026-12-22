#!/bin/sh
# 硬件流量卸载开关（ZX279131 PP CLA / zx279131_pp_offload）
#   offload.sh on      硬件卸载 + 软件快速路径
#   offload.sh off     全关（排障：能抓包、nft 计数会涨、conntrack 看得见）
#   offload.sh soft    只开软件快速路径
#   offload.sh status  当前值 + PP 通道状态

case "$1" in
on)
	uci -q set firewall.@defaults[0].flow_offloading='1'
	uci -q set firewall.@defaults[0].flow_offloading_hw='1'
	uci -q commit firewall
	/etc/init.d/firewall restart >/dev/null 2>&1
	echo "offload = hardware"
	;;
soft)
	uci -q set firewall.@defaults[0].flow_offloading='1'
	uci -q set firewall.@defaults[0].flow_offloading_hw='0'
	uci -q commit firewall
	/etc/init.d/firewall restart >/dev/null 2>&1
	echo "offload = software"
	;;
off)
	uci -q set firewall.@defaults[0].flow_offloading='0'
	uci -q set firewall.@defaults[0].flow_offloading_hw='0'
	uci -q commit firewall
	/etc/init.d/firewall restart >/dev/null 2>&1
	echo "offload = disabled"
	;;
status|"")
	echo "flow_offloading    = $(uci -q get firewall.@defaults[0].flow_offloading)"
	echo "flow_offloading_hw = $(uci -q get firewall.@defaults[0].flow_offloading_hw)"
	[ -r /sys/kernel/debug/zx279131-pp/offload ] && \
		echo "pp: $(cat /sys/kernel/debug/zx279131-pp/offload)"
	nft list ruleset 2>/dev/null | grep -q 'flags offload' \
		&& echo "nft: flowtable 带 offload 标志" \
		|| echo "nft: 没有 offload 标志的 flowtable"
	;;
*)
	echo "usage: $0 {on|soft|off|status}"
	exit 1
	;;
esac
exit 0
