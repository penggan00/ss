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

if [[ -f /etc/hysteria/config.yaml ]]; then
  LISTEN_PORTS="$(sed -n 's/^listen:[[:space:]]*//p' /etc/hysteria/config.yaml | head -n 1)"
  LISTEN_PORTS="${LISTEN_PORTS#:}"
  if [[ ! "$LISTEN_PORTS" =~ ^([0-9]{1,5})(-([0-9]{1,5}))?$ ]]; then
    echo "无法从 /etc/hysteria/config.yaml 解析监听端口，未清理防火墙规则。" >&2
    exit 1
  fi

  PORT_START=$((10#${BASH_REMATCH[1]}))
  PORT_END="${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}"
  PORT_END=$((10#$PORT_END))
  if (( PORT_START < 1 || PORT_END > 65535 || PORT_START > PORT_END )); then
    echo "配置中的监听端口范围无效，未清理防火墙规则。" >&2
    exit 1
  fi

  PORT_RANGE="${PORT_START}"
  IPT_RANGE="${PORT_START}"
  UFW_RANGE="${PORT_START}"
  if (( PORT_START != PORT_END )); then
    PORT_RANGE="${PORT_START}-${PORT_END}"
    IPT_RANGE="${PORT_START}:${PORT_END}"
    UFW_RANGE="${PORT_START}:${PORT_END}"
  fi
  UFW_COMMENT="Hysteria2-${PORT_START}-${PORT_END}"
  RULE_COMMENT="hysteria2-${PORT_START}-${PORT_END}"

  if command -v ufw >/dev/null 2>&1 &&
     ufw status 2>/dev/null | grep -q '^Status: active'; then
    while IFS= read -r rule_number; do
      [[ -n "$rule_number" ]] && ufw --force delete "$rule_number"
    done < <(
      ufw status numbered 2>/dev/null |
        awk -v marker="$UFW_COMMENT" 'index($0, marker) { line=$0; sub(/^\[[[:space:]]*/, "", line); sub(/\].*$/, "", line); print line }' |
        sort -rn
    )
  fi

  if command -v firewall-cmd >/dev/null 2>&1 &&
     firewall-cmd --state >/dev/null 2>&1; then
    if firewall-cmd --permanent --query-port="${PORT_RANGE}/udp" >/dev/null 2>&1; then
      firewall-cmd --permanent --remove-port="${PORT_RANGE}/udp"
      firewall-cmd --reload
    elif firewall-cmd --query-port="${PORT_RANGE}/udp" >/dev/null 2>&1; then
      firewall-cmd --remove-port="${PORT_RANGE}/udp"
    fi
  fi

  for ipt in iptables ip6tables; do
    if command -v "$ipt" >/dev/null 2>&1 &&
       "$ipt" -S INPUT >/dev/null 2>&1; then
      while "$ipt" -C INPUT -p udp --dport "$IPT_RANGE" \
          -m comment --comment "$RULE_COMMENT" -j ACCEPT 2>/dev/null; do
        "$ipt" -D INPUT -p udp --dport "$IPT_RANGE" \
          -m comment --comment "$RULE_COMMENT" -j ACCEPT
      done
    fi
  done

  if command -v nft >/dev/null 2>&1; then
    while IFS=$'\t' read -r family table chain handle; do
      [[ -n "$handle" ]] &&
        nft delete rule "$family" "$table" "$chain" handle "$handle"
    done < <(
      nft -a list ruleset 2>/dev/null |
        awk -v marker="$RULE_COMMENT" '
          /^table / { family=$2; table=$3; sub(/\{.*/, "", table) }
          /^[[:space:]]*chain / { chain=$2; sub(/\{.*/, "", chain) }
          index($0, marker) && index($0, "handle ") {
            for (i=1; i<NF; i++) if ($i=="handle") {
              print family "\t" table "\t" chain "\t" $(i+1)
              break
            }
          }'
    )
  fi
fi

rm -f /usr/local/bin/hysteria /var/log/hysteria.log /var/log/hysteria.err
rm -f /usr/local/sbin/hysteria-firewall-open
rm -rf /etc/hysteria

echo "Hysteria 服务、二进制、配置、独立日志及匹配的本机防火墙规则已删除；证书未删除。"
