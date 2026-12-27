#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "$#" -ne 3 ]]; then
  echo "用法：bash hysteria2-install.sh <域名> <端口或端口范围> <密码>" >&2
  echo "示例：bash hysteria2-install.sh hy.example.com 51000-51200 '请替换为自定义密码'" >&2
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
  echo "端口格式无效，请用单端口或范围（例如 443 或 51000-51200）" >&2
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
  apk add --no-cache curl ca-certificates nftables
elif [[ -f /etc/debian_version ]]; then
  OS="debian"
  apt-get update
  apt-get install -y curl ca-certificates nftables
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

[Service]
Type=simple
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
  if systemctl is-active --quiet hysteria-server; then
    systemctl restart hysteria-server
  else
    systemctl start hysteria-server
  fi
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
    after firewall
}
EOF
  chmod 755 /etc/init.d/hysteria
  rc-update add hysteria default
  if rc-service hysteria status >/dev/null 2>&1; then
    rc-service hysteria restart
  else
    rc-service hysteria start
  fi
fi

echo
echo "Hysteria v${HY_VERSION} 已安装。"
echo "端口范围：UDP ${PORT_RANGE}（云安全组和本机防火墙需放行）"
echo "服务端口跳跃依赖 nftables/iptables；脚本已安装 nftables。"
if [[ "$OS" == "debian" ]]; then
  systemctl --no-pager --full status hysteria-server || true
else
  rc-service hysteria status || true
fi
echo
echo "客户端分享链接（含密码，请勿公开）："
echo "hysteria2://${PASSWORD}@${DOMAIN}:${PORT_START}/?sni=${DOMAIN}#${DOMAIN}"
echo "如需客户端端口跳跃，请在客户端配置 server: ${DOMAIN}:${PORT_RANGE} 和 hopInterval: 30s。"
