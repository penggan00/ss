#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "请以 root 身份运行" >&2
  exit 1
fi

if command -v systemctl >/dev/null 2>&1; then
  systemctl disable --now hysteria-server 2>/dev/null || true
  rm -f /etc/systemd/system/hysteria-server.service
  systemctl daemon-reload
elif command -v rc-service >/dev/null 2>&1; then
  rc-service hysteria stop 2>/dev/null || true
  rc-update del hysteria default 2>/dev/null || true
  rm -f /etc/init.d/hysteria
fi

rm -f /usr/local/bin/hysteria /var/log/hysteria.log /var/log/hysteria.err
rm -rf /etc/hysteria

echo "Hysteria 服务、二进制、配置和独立日志已删除；证书未删除。"
