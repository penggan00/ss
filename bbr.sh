#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "请使用 root 权限运行。" >&2
    exit 1
fi

if [[ -f /etc/alpine-release ]]; then
    OS="alpine"
    CONFIG_FILE="/etc/sysctl.conf"
elif [[ -f /etc/debian_version ]]; then
    OS="debian"
    CONFIG_FILE="/etc/sysctl.d/99-bbr.conf"
else
    echo "暂不支持此系统；仅支持 Debian 系和 Alpine。" >&2
    exit 1
fi

if ! command -v sysctl >/dev/null 2>&1; then
    echo "未找到 sysctl 命令。" >&2
    exit 1
fi

available_cc="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)"
if ! grep -qw bbr <<<"$available_cc"; then
    if command -v modprobe >/dev/null 2>&1; then
        modprobe tcp_bbr 2>/dev/null || true
    fi
    available_cc="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)"
fi

if ! grep -qw bbr <<<"$available_cc"; then
    echo "当前内核未提供 BBR（可用算法: ${available_cc:-无}），未修改配置。" >&2
    exit 1
fi

if ! sysctl -w net.core.default_qdisc=fq >/dev/null; then
    echo "无法设置 fq 队列规则，未修改持久化配置。" >&2
    exit 1
fi
if ! sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null; then
    echo "无法启用 BBR，未修改持久化配置。" >&2
    exit 1
fi

remove_bbr_settings() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    sed -i -E \
        -e '/^[[:space:]]*-?net\.core\.default_qdisc[[:space:]]*=/d' \
        -e '/^[[:space:]]*-?net\.ipv4\.tcp_congestion_control[[:space:]]*=/d' \
        "$file"
}

mkdir -p /etc/sysctl.d
remove_bbr_settings /etc/sysctl.conf
while IFS= read -r -d '' file; do
    remove_bbr_settings "$file"
done < <(find /etc/sysctl.d -type f -print0)

if [[ "$OS" == "debian" ]]; then
    printf '%s\n' \
        'net.core.default_qdisc=fq' \
        'net.ipv4.tcp_congestion_control=bbr' >"$CONFIG_FILE"
else
    printf '%s\n' \
        'net.core.default_qdisc=fq' \
        'net.ipv4.tcp_congestion_control=bbr' >>"$CONFIG_FILE"
fi

if grep -qw tcp_bbr /proc/modules 2>/dev/null; then
    if [[ "$OS" == "alpine" ]]; then
        touch /etc/modules
        if ! grep -qxF tcp_bbr /etc/modules; then
            printf '%s\n' tcp_bbr >>/etc/modules
        fi
    else
        mkdir -p /etc/modules-load.d
        printf '%s\n' tcp_bbr >/etc/modules-load.d/tcp_bbr.conf
    fi
fi

current_cc="$(sysctl -n net.ipv4.tcp_congestion_control)"
current_qdisc="$(sysctl -n net.core.default_qdisc)"
if [[ "$current_cc" != "bbr" || "$current_qdisc" != "fq" ]]; then
    echo "配置已写入，但运行时验证失败（拥塞控制: $current_cc；队列规则: $current_qdisc）。" >&2
    exit 1
fi

echo "BBR 已启用并写入 $CONFIG_FILE；当前拥塞控制: $current_cc，默认队列规则: $current_qdisc。"
