#!/usr/bin/env bash
set -Eeuo pipefail

uninstall_hysteria() {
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
    local listen_ports port_start port_end port_range ipt_range ufw_range
    local ufw_comment rule_comment
    listen_ports="$(sed -n 's/^listen:[[:space:]]*//p' /etc/hysteria/config.yaml | head -n 1)"
    listen_ports="${listen_ports#:}"
    if [[ ! "$listen_ports" =~ ^([0-9]{1,5})(-([0-9]{1,5}))?$ ]]; then
      echo "无法从 /etc/hysteria/config.yaml 解析监听端口，未清理防火墙规则。" >&2
      exit 1
    fi

    port_start=$((10#${BASH_REMATCH[1]}))
    port_end="${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}"
    port_end=$((10#$port_end))
    if (( port_start < 1 || port_end > 65535 || port_start > port_end )); then
      echo "配置中的监听端口范围无效，未清理防火墙规则。" >&2
      exit 1
    fi

    port_range="$port_start"
    ipt_range="$port_start"
    ufw_range="$port_start"
    if (( port_start != port_end )); then
      port_range="${port_start}-${port_end}"
      ipt_range="${port_start}:${port_end}"
      ufw_range="${port_start}:${port_end}"
    fi
    ufw_comment="Hysteria2-${port_start}-${port_end}"
    rule_comment="hysteria2-${port_start}-${port_end}"

    if command -v ufw >/dev/null 2>&1 &&
       ufw status 2>/dev/null | grep -q '^Status: active'; then
      while IFS= read -r rule_number; do
        [[ -n "$rule_number" ]] && ufw --force delete "$rule_number"
      done < <(
        ufw status numbered 2>/dev/null |
          awk -v marker="$ufw_comment" -v udp_range="${ufw_range}/udp" \
            'index($0, marker) { for (i=1; i<=NF; i++) if ($i == udp_range) { line=$0; sub(/^\[[[:space:]]*/, "", line); sub(/\].*$/, "", line); print line; break } }' |
          sort -rn
      )
    fi

    if command -v firewall-cmd >/dev/null 2>&1 &&
       firewall-cmd --state >/dev/null 2>&1; then
      if firewall-cmd --permanent --query-port="${port_range}/udp" >/dev/null 2>&1; then
        firewall-cmd --permanent --remove-port="${port_range}/udp"
        firewall-cmd --reload
      elif firewall-cmd --query-port="${port_range}/udp" >/dev/null 2>&1; then
        firewall-cmd --remove-port="${port_range}/udp"
      fi
    fi

    for ipt in iptables ip6tables; do
      if command -v "$ipt" >/dev/null 2>&1 &&
         "$ipt" -S INPUT >/dev/null 2>&1; then
        while "$ipt" -C INPUT -p udp --dport "$ipt_range" \
            -m comment --comment "$rule_comment" -j ACCEPT 2>/dev/null; do
          "$ipt" -D INPUT -p udp --dport "$ipt_range" \
            -m comment --comment "$rule_comment" -j ACCEPT
        done
      fi
    done

    if command -v nft >/dev/null 2>&1; then
      while IFS=$'\t' read -r family table chain handle; do
        [[ -n "$handle" ]] &&
          nft delete rule "$family" "$table" "$chain" handle "$handle"
      done < <(
        nft -a list ruleset 2>/dev/null |
          awk -v marker="$rule_comment" -v port_range="$port_range" '
            /^table / { family=$2; table=$3; sub(/\{.*/, "", table) }
            /^[[:space:]]*chain / { chain=$2; sub(/\{.*/, "", chain) }
            index($0, marker) && $0 ~ ("udp dport " port_range "([[:space:]]|$)") && index($0, "handle ") {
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

  echo "Hysteria 服务、二进制、配置、独立日志及匹配的本机 UDP 防火墙规则已删除；TCP 规则和证书未删除。"
}

if [[ "${1:-}" == "del" ]]; then
  if [[ "$#" -ne 1 ]]; then
    echo "用法：bash hysteria2-install.sh del" >&2
    exit 2
  fi
  uninstall_hysteria
  exit 0
fi

if [[ "$#" -ne 3 ]]; then
  echo "用法：bash hysteria2-install.sh <域名> <端口或端口范围> <密码> 或 bash hysteria2-install.sh del" >&2
  exit 2
fi

DOMAIN="$1"
PORT_RANGE="$2"
PASSWORD="$3"

if [[ ! "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(\.([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?))+$ ]]; then
  echo "域名格式无效：${DOMAIN}" >&2
  exit 2
fi

if [[ ! "$PORT_RANGE" =~ ^([0-9]{1,5})(-([0-9]{1,5}))?$ ]]; then
  exit 2
fi
PORT_START=$((10#${BASH_REMATCH[1]}))
PORT_END="${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}"
PORT_END=$((10#$PORT_END))
if (( PORT_START < 1 || PORT_END > 65535 || PORT_START > PORT_END )); then
  echo "端口必须在 1-65535 范围内，且范围起始端口不能大于结束端口" >&2
  exit 2
fi

if [[ ${#PASSWORD} -lt 8 || ! "$PASSWORD" =~ ^[A-Za-z0-9._~-]+$ ]]; then
  echo "密码至少 8 位，只能使用字母、数字、点、下划线、波浪号和连字符" >&2
  exit 2
fi

CERT="/etc/letsencrypt/live/${DOMAIN}/fullchain.pem"
KEY="/etc/letsencrypt/live/${DOMAIN}/privkey.pem"
HY_VERSION="2.14.1"
case "$(uname -m)" in
  x86_64|amd64)
    HY_ARCH="amd64"
    HY_SHA256="365d2ad2c8c3c5318930ed85f9ed2c204154af4159da327d44253f66fc200115"
    ;;
  aarch64|arm64)
    HY_ARCH="arm64"
    HY_SHA256="01dc94b66fbe0b59e8ccfcc9884bf86436f705aa85d5ad91b41e4392edc2ac18"
    ;;
  armv7l|armv7)
    HY_ARCH="arm"
    HY_SHA256="9bf65ae191a76abac803020cf6921c0e8d1d9207831dbd2fc326c432c78ab0c8"
    ;;
  *)
    echo "暂不支持 CPU 架构：$(uname -m)（支持 x86_64、aarch64、armv7l）" >&2
    exit 1
    ;;
esac
HY_FILE="hysteria-linux-${HY_ARCH}-v${HY_VERSION}"
BINARY_COMMIT="27ad32f0cefd76e707f1972ff91039dcffc85b4d"
GITHUB_URL="https://github.com/penggan00/ss/raw/${BINARY_COMMIT}/${HY_FILE}"
UPSTREAM_URL="https://github.com/HyNetworks/hysteria/releases/download/app/v${HY_VERSION}/hysteria-linux-${HY_ARCH}"
TMP_BIN="$(mktemp)"
trap 'rm -f "$TMP_BIN"' EXIT

if [[ "${EUID}" -ne 0 ]]; then
  echo "请以 root 身份运行" >&2
  exit 1
fi

if [[ ! -f "$CERT" || ! -f "$KEY" ]]; then
  echo "证书或私钥文件不存在：" >&2
  echo "  $CERT" >&2
  echo "  $KEY" >&2
  exit 1
fi

if [[ -f /etc/alpine-release ]]; then
  OS="alpine"
  apk add --no-cache curl ca-certificates nftables jq openrc
elif [[ -f /etc/debian_version ]]; then
  OS="debian"
  apt-get update
  apt-get install -y curl ca-certificates nftables jq
else
  echo "仅支持 Debian/Ubuntu 和 Alpine" >&2
  exit 1
fi

download_and_verify() {
  local url="$1"
  curl -fL --retry 3 --connect-timeout 10 -o "$TMP_BIN" "$url"
  printf '%s  %s\n' "$HY_SHA256" "$TMP_BIN" | sha256sum -c -
}

echo ">>> 下载 Hysteria v${HY_VERSION}（优先 GitHub 仓库）..."
if ! download_and_verify "$GITHUB_URL"; then
  echo "GitHub 仓库下载或校验失败，改用官方 release..." >&2
  download_and_verify "$UPSTREAM_URL"
fi
install -m 0755 "$TMP_BIN" /usr/local/bin/hysteria

if [[ "$OS" == "alpine" ]] &&
   ! command -v supervise-daemon >/dev/null 2>&1; then
  echo "Alpine OpenRC 的 supervise-daemon 不可用；无法安全配置服务自启。" >&2
  exit 1
fi
if [[ "$OS" == "alpine" ]] &&
   { ! command -v rc-service >/dev/null 2>&1 || ! command -v rc-update >/dev/null 2>&1; }; then
  echo "Alpine OpenRC 管理命令不可用；无法配置服务自启。" >&2
  exit 1
fi

cat > /usr/local/sbin/hysteria-firewall-open <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail
PORT_START="${PORT_START}"
PORT_END="${PORT_END}"
PORT_RANGE="${PORT_RANGE}"
NFT_COMMENT="hysteria2-\${PORT_START}-\${PORT_END}"
UFW_RANGE="\${PORT_START}"
if [[ "\${PORT_START}" != "\${PORT_END}" ]]; then
  UFW_RANGE="\${PORT_START}:\${PORT_END}"
fi
UFW_COMMENT="Hysteria2-\${PORT_START}-\${PORT_END}"
UFW_ACTIVE=0
FIREWALLD_ACTIVE=0
FIREWALL_HANDLED=0

if command -v ufw >/dev/null 2>&1 &&
   ufw status 2>/dev/null | grep -q '^Status: active'; then
  UFW_ACTIVE=1
  FIREWALL_HANDLED=1
  if ! ufw status 2>/dev/null | grep -Fq "\${UFW_COMMENT}"; then
    ufw allow "\${UFW_RANGE}/udp" comment "\${UFW_COMMENT}"
  fi
fi

if command -v firewall-cmd >/dev/null 2>&1 &&
   firewall-cmd --state >/dev/null 2>&1; then
  FIREWALLD_ACTIVE=1
  FIREWALL_HANDLED=1
  if ! firewall-cmd --permanent --query-port="\${PORT_RANGE}/udp" >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="\${PORT_RANGE}/udp"
    firewall-cmd --reload
  fi
fi

if [[ "\${UFW_ACTIVE}" -eq 0 && "\${FIREWALLD_ACTIVE}" -eq 0 ]] &&
   command -v iptables >/dev/null 2>&1 &&
   iptables -S INPUT >/dev/null 2>&1; then
  FIREWALL_HANDLED=1
  IPT_RANGE="\${PORT_START}"
  if [[ "\${PORT_START}" != "\${PORT_END}" ]]; then
    IPT_RANGE="\${PORT_START}:\${PORT_END}"
  fi
  if ! iptables -C INPUT -p udp --dport "\${IPT_RANGE}" -m comment --comment "\${NFT_COMMENT}" -j ACCEPT 2>/dev/null; then
    iptables -I INPUT 1 -p udp --dport "\${IPT_RANGE}" -m comment --comment "\${NFT_COMMENT}" -j ACCEPT
  fi
fi

if [[ "\${UFW_ACTIVE}" -eq 0 && "\${FIREWALLD_ACTIVE}" -eq 0 ]] &&
   command -v ip6tables >/dev/null 2>&1 &&
   ip6tables -S INPUT >/dev/null 2>&1; then
  FIREWALL_HANDLED=1
  IPT_RANGE="\${PORT_START}"
  if [[ "\${PORT_START}" != "\${PORT_END}" ]]; then
    IPT_RANGE="\${PORT_START}:\${PORT_END}"
  fi
  if ! ip6tables -C INPUT -p udp --dport "\${IPT_RANGE}" -m comment --comment "\${NFT_COMMENT}" -j ACCEPT 2>/dev/null; then
    ip6tables -I INPUT 1 -p udp --dport "\${IPT_RANGE}" -m comment --comment "\${NFT_COMMENT}" -j ACCEPT
  fi
fi

if command -v nft >/dev/null 2>&1 &&
   [[ "\${UFW_ACTIVE}" -eq 0 && "\${FIREWALLD_ACTIVE}" -eq 0 ]]; then
  RULESET="\$(nft -j list ruleset)"
  while IFS=\$'\\t' read -r FAMILY TABLE CHAIN; do
    [[ -n "\${FAMILY}" ]] || continue
    FIREWALL_HANDLED=1
    if nft -a list chain "\${FAMILY}" "\${TABLE}" "\${CHAIN}" 2>/dev/null | grep -Fq "\${NFT_COMMENT}"; then
      continue
    fi
    nft insert rule "\${FAMILY}" "\${TABLE}" "\${CHAIN}" udp dport "\${PORT_RANGE}" accept comment "\${NFT_COMMENT}"
  done < <(jq -r '.nftables[]?.chain? | select(.hook == "input") | [.family, .table, .name] | @tsv' <<< "\${RULESET}")
fi

if [[ "\${FIREWALL_HANDLED}" -eq 1 ]]; then
  echo "已在检测到的本机防火墙中放行 UDP \${PORT_RANGE}。"
else
  echo "未检测到受支持的活动本机防火墙；若启用了其他防火墙，请手动放行 UDP \${PORT_RANGE}。" >&2
fi
EOF
chmod 0755 /usr/local/sbin/hysteria-firewall-open

echo ">>> 配置本机 UDP 防火墙规则..."
/usr/local/sbin/hysteria-firewall-open

mkdir -p /etc/hysteria
cat > /etc/hysteria/config.yaml <<EOF
listen: :${PORT_RANGE}

tls:
  cert: ${CERT}
  key: ${KEY}

auth:
  type: password
  password: ${PASSWORD}

masquerade:
  type: proxy
  proxy:
    url: https://www.bing.com
    rewriteHost: true
EOF
chmod 600 /etc/hysteria/config.yaml

if [[ "$OS" == "debian" ]]; then
  cat > /etc/systemd/system/hysteria-server.service <<'EOF'
[Unit]
Description=Hysteria2 Server
Wants=network-online.target
After=network-online.target
After=nftables.service firewalld.service ufw.service

[Service]
Type=simple
ExecStartPre=/usr/local/sbin/hysteria-firewall-open
ExecStart=/usr/local/bin/hysteria server -c /etc/hysteria/config.yaml
Restart=always
RestartSec=3
LimitNOFILE=1048576
User=root

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable hysteria-server
  systemctl restart hysteria-server
else
  cat > /etc/init.d/hysteria <<'EOF'
#!/sbin/openrc-run
name="hysteria"
description="Hysteria2 Server"
supervisor=supervise-daemon
command="/usr/local/bin/hysteria"
command_args="server -c /etc/hysteria/config.yaml"
respawn_delay=3
respawn_max=0
pidfile="/run/${RC_SVCNAME}.pid"

depend() {
    need net
    after firewall nftables
}

start_pre() {
    /usr/local/sbin/hysteria-firewall-open
}
EOF
  chmod 755 /etc/init.d/hysteria
  rc-update add hysteria default
  rc-service hysteria restart || rc-service hysteria start
fi

echo
echo "Hysteria v${HY_VERSION} 已安装。"
echo "端口范围：UDP ${PORT_RANGE}（另需检查云安全组/网络 ACL）"
if [[ "$OS" == "debian" ]]; then
  if ! systemctl is-active --quiet hysteria-server; then
    systemctl --no-pager --full status hysteria-server || true
    echo "Hysteria 服务未运行，请检查 journalctl -u hysteria-server" >&2
    exit 1
  fi
  if ! systemctl is-enabled --quiet hysteria-server; then
    echo "Hysteria 服务未设置开机自启" >&2
    exit 1
  fi
  echo "服务状态：运行中；开机自启：已启用"
else
  if ! rc-service hysteria status; then
    echo "Hysteria 服务未运行，请检查 /var/log/messages" >&2
    exit 1
  fi
  if [[ ! -e /etc/runlevels/default/hysteria ]]; then
    echo "Hysteria 服务未加入 default 启动级别" >&2
    exit 1
  fi
  echo "服务状态：运行中；开机自启：已启用"
fi
echo
echo "客户端分享链接（含密码，请勿公开）："
echo "hysteria2://${PASSWORD}@${DOMAIN}:${PORT_START}/?sni=${DOMAIN}#${DOMAIN}"
echo "如需客户端端口跳跃，请在客户端配置 server: ${DOMAIN}:${PORT_RANGE} 和 hopInterval: 30s。"
echo "注意：还需在云厂商安全组/网络 ACL 放行 UDP ${PORT_RANGE}。"
