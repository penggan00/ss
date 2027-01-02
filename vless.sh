#!/usr/bin/env bash

# VLESS Reality installer for Debian 12+
# Supports only:
#   vlpt  - VLESS-TCP-Reality-ENC
#   xhpt  - VLESS-XHTTP-Reality-ENC

set -Eeuo pipefail

export LANG=C.UTF-8

OWNER="penggan00"
REPO="ss"
BRANCH="main"
OWN_REPO_RAW="https://raw.githubusercontent.com/${OWNER}/${REPO}/${BRANCH}"
XRAY_RELEASE_API="https://api.github.com/repos/XTLS/Xray-core/releases/latest"

STATE_DIR="/etc/vless"
XRAY_DIR="/usr/local/bin"
CONFIG_DIR="/usr/local/etc/xray"
CONFIG_FILE="${CONFIG_DIR}/config.json"
SERVICE_FILE="/etc/systemd/system/xray-vless.service"
LINK_FILE="${STATE_DIR}/links.txt"

if [[ $EUID -ne 0 ]]; then
  echo "请使用 root 用户运行。" >&2
  exit 1
fi

require_command() {
  command -v "$1" >/dev/null 2>&1
}

install_dependencies() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y curl unzip ca-certificates openssl
}

check_debian() {
  if [[ ! -r /etc/os-release ]]; then
    echo "无法识别操作系统：缺少 /etc/os-release。" >&2
    exit 1
  fi

  # shellcheck disable=SC1091
  source /etc/os-release
  if [[ "${ID:-}" != "debian" ]] || (( ${VERSION_ID:-0} < 12 )); then
    echo "此脚本仅支持 Debian 12 或更高版本（当前：${PRETTY_NAME:-未知}）。" >&2
    exit 1
  fi
}

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *) echo "不支持的 CPU 架构：$(uname -m)" >&2; exit 1 ;;
  esac
}

download_xray() {
  local arch="$1"
  local repo_file
  local tmp_zip="/tmp/xray-latest.zip"

  if [[ "$arch" == "amd64" ]]; then
    repo_file="${OWN_REPO_RAW}/xray-amd64"
  else
    repo_file="${OWN_REPO_RAW}/xray-arm64"
  fi

  mkdir -p "$XRAY_DIR"
  rm -f "$tmp_zip"

  echo "正在优先从自己的仓库下载 Xray..."
  if curl -fL --retry 3 --connect-timeout 10 -o "${XRAY_DIR}/xray" "$repo_file"; then
    chmod 755 "${XRAY_DIR}/xray"
    echo "已从 ${OWNER}/${REPO} 下载核心。"
    return
  fi

  echo "本仓库资源不可用，回退到 Xray 官方最新发布包..."
  local tag asset
  tag="$(curl -fsSL "$XRAY_RELEASE_API" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n1)"
  [[ -n "$tag" ]] || { echo "无法获取 Xray 最新版本。" >&2; exit 1; }

  if [[ "$arch" == "amd64" ]]; then
    asset="Xray-linux-64.zip"
  else
    asset="Xray-linux-arm64-v8a.zip"
  fi

  curl -fL --retry 3 -o "$tmp_zip" \
    "https://github.com/XTLS/Xray-core/releases/download/${tag}/${asset}"
  rm -rf /tmp/xray-official
  mkdir -p /tmp/xray-official
  unzip -qo "$tmp_zip" -d /tmp/xray-official
  install -m 0755 /tmp/xray-official/xray "${XRAY_DIR}/xray"
  rm -rf /tmp/xray-official
  rm -f "$tmp_zip"
  echo "已从官方发布包安装 Xray ${tag}。"
}

random_port() {
  shuf -i 20000-65000 -n 1
}

generate_config() {
  local uuid="$1"
  local private_key="$2"
  local public_key="$3"
  local short_id="$4"
  local decryption="$5"
  local sni="$6"
  local tcp_port="$7"
  local xhttp_port="$8"
  local enable_tcp="$9"
  local enable_xhttp="${10}"

  mkdir -p "$CONFIG_DIR"
  cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
EOF

  local first=true

  if [[ "$enable_tcp" == "yes" ]]; then
    cat >> "$CONFIG_FILE" <<EOF
    {
      "tag": "vlpt-tcp-reality",
      "listen": "::",
      "port": ${tcp_port},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${uuid}",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "fingerprint": "chrome",
          "dest": "${sni}:443",
          "serverNames": ["${sni}"],
          "privateKey": "${private_key}",
          "shortIds": ["${short_id}"]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"]
      }
    }
EOF
    first=false
  fi

  if [[ "$enable_xhttp" == "yes" ]]; then
    if [[ "$first" == "false" ]]; then
      echo "," >> "$CONFIG_FILE"
    fi
    cat >> "$CONFIG_FILE" <<EOF
    {
      "tag": "xhpt-xhttp-reality",
      "listen": "::",
      "port": ${xhttp_port},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${uuid}",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "${decryption}"
      },
      "streamSettings": {
        "network": "xhttp",
        "security": "reality",
        "realitySettings": {
          "fingerprint": "chrome",
          "target": "${sni}:443",
          "serverNames": ["${sni}"],
          "privateKey": "${private_key}",
          "shortIds": ["${short_id}"]
        },
        "xhttpSettings": {
          "host": "",
          "path": "${uuid}-xh",
          "mode": "auto"
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"]
      }
    }
EOF
  fi

  cat >> "$CONFIG_FILE" <<'EOF'
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    },
    {
      "protocol": "blackhole",
      "tag": "block"
    }
  ]
}
EOF
}

write_service() {
  cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Xray VLESS Reality
Documentation=https://github.com/XTLS/Xray-core
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=nobody
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
ExecStart=${XRAY_DIR}/xray run -config ${CONFIG_FILE}
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now xray-vless.service
}

install_xray_and_config() {
  check_debian
  if ! require_command curl || ! require_command unzip || ! require_command openssl; then
    install_dependencies
  fi

  local arch
  arch="$(detect_arch)"
  download_xray "$arch"

  if ! "${XRAY_DIR}/xray" version >/dev/null 2>&1; then
    echo "下载的 Xray 核心无法运行。" >&2
    exit 1
  fi

  local enable_tcp="${vlpt:-}"
  local enable_xhttp="${xhpt:-}"
  if [[ -n "$enable_tcp" ]]; then enable_tcp=yes; else enable_tcp=no; fi
  if [[ -n "$enable_xhttp" ]]; then enable_xhttp=yes; else enable_xhttp=no; fi

  if [[ "$enable_tcp" == "no" && "$enable_xhttp" == "no" ]]; then
    echo "请选择协议："
    echo "  1) Vless-tcp-reality-enc (vlpt)"
    echo "  2) Vless-xhttp-reality-enc (xhpt)"
    echo "  3) 两者都安装"
    read -r -p "请输入选项 [1-3]: " choice
    case "$choice" in
      1) enable_tcp=yes ;;
      2) enable_xhttp=yes ;;
      3) enable_tcp=yes; enable_xhttp=yes ;;
      *) echo "无效选项。" >&2; exit 1 ;;
    esac
  fi

  mkdir -p "$STATE_DIR"
  local provided_uuid="${uuid:-}"
  local uuid sni tcp_port xhttp_port
  uuid="${provided_uuid:-$("${XRAY_DIR}/xray" uuid)}"
  if [[ ! "$uuid" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]; then
    echo "UUID 格式无效，必须是标准的 8-4-4-4-12 UUID。" >&2
    exit 1
  fi
  sni="${reym:-apple.com}"

  local tcp_port_file="${STATE_DIR}/tcp.port"
  local xhttp_port_file="${STATE_DIR}/xhttp.port"
  local sni_file="${STATE_DIR}/sni"

  if [[ "$enable_tcp" == "yes" ]]; then
    tcp_port="${vlpt:-}"
    [[ -n "$tcp_port" ]] || tcp_port="$(random_port)"
  fi
  if [[ "$enable_xhttp" == "yes" ]]; then
    xhttp_port="${xhpt:-}"
    [[ -n "$xhttp_port" ]] || xhttp_port="$(random_port)"
  fi

  local key_output private_key public_key short_id
  key_output="$("${XRAY_DIR}/xray" x25519)"
  private_key="$(echo "$key_output" | sed -n 's/^PrivateKey: //p')"
  public_key="$(echo "$key_output" | sed -n 's/^Password (PublicKey): //p')"
  short_id="$(openssl rand -hex 8 2>/dev/null || hexdump -vn8 -e '8/1 "%02x"' /dev/urandom)"

  local vlessenc_output decryption encryption
  vlessenc_output="$("${XRAY_DIR}/xray" vlessenc)"
  decryption="$(echo "$vlessenc_output" | sed -n 's/^"decryption": *"\([^"]*\)".*/\1/p' | head -n1)"
  encryption="$(echo "$vlessenc_output" | sed -n 's/^"encryption": *"\([^"]*\)".*/\1/p' | head -n1)"
  [[ -n "$decryption" && -n "$encryption" ]] || {
    echo "无法从 Xray 生成 VLESS ENC 密钥。" >&2
    exit 1
  }

  generate_config "$uuid" "$private_key" "$public_key" "$short_id" \
    "$decryption" "$sni" "${tcp_port:-0}" "${xhttp_port:-0}" \
    "$enable_tcp" "$enable_xhttp"

  "${XRAY_DIR}/xray" -test -config "$CONFIG_FILE" >/dev/null
  write_service

  cat > "${STATE_DIR}/uuid" <<EOF
$uuid
EOF
  echo "$sni" > "$sni_file"
  echo "$public_key" > "${STATE_DIR}/public-key"
  echo "$short_id" > "${STATE_DIR}/short-id"
  echo "$decryption" > "${STATE_DIR}/decryption"
  echo "$encryption" > "${STATE_DIR}/encryption"

  local server_ip
  server_ip="$(curl -4fsSL --max-time 10 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')"

  : > "$LINK_FILE"
  if [[ "$enable_tcp" == "yes" ]]; then
    echo "$tcp_port" > "$tcp_port_file"
    local tcp_link
    tcp_link="vless://${uuid}@${server_ip}:${tcp_port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=chrome&pbk=${public_key}&sid=${short_id}&type=tcp&headerType=none#VLESS-TCP-Reality-${sni}"
    echo "$tcp_link" >> "$LINK_FILE"
  fi

  if [[ "$enable_xhttp" == "yes" ]]; then
    echo "$xhttp_port" > "$xhttp_port_file"
    local xhttp_link
    xhttp_link="vless://${uuid}@${server_ip}:${xhttp_port}?encryption=${encryption}&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=chrome&pbk=${public_key}&sid=${short_id}&type=xhttp&path=${uuid}-xh&mode=auto#VLESS-XHTTP-Reality-${sni}"
    echo "$xhttp_link" >> "$LINK_FILE"
  fi

  echo
  echo "VLESS 安装完成。"
  echo "节点链接已保存到：${LINK_FILE}"
  echo
  cat "$LINK_FILE"
}

show_status() {
  systemctl status xray-vless.service --no-pager || true
  [[ -f "$LINK_FILE" ]] && { echo; echo "节点链接："; cat "$LINK_FILE"; }
}

show_links() {
  [[ -f "$LINK_FILE" ]] || { echo "尚未安装配置。"; exit 1; }
  cat "$LINK_FILE"
}

uninstall() {
  if systemctl is-active --quiet xray-vless.service; then
    systemctl stop xray-vless.service || {
      echo "无法停止 xray-vless.service，未删除文件。" >&2
      exit 1
    }
  fi
  if systemctl is-enabled --quiet xray-vless.service; then
    systemctl disable xray-vless.service || {
      echo "无法禁用 xray-vless.service，未删除文件。" >&2
      exit 1
    }
  fi

  local process_pattern="^${XRAY_DIR}/xray run -config ${CONFIG_FILE}$"
  local pids pid
  pids="$(pgrep -f "$process_pattern" || true)"
  if [[ -n "$pids" ]]; then
    while IFS= read -r pid; do
      [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
    done <<< "$pids"
    for _ in {1..5}; do
      pgrep -f "$process_pattern" >/dev/null || break
      sleep 1
    done
    pids="$(pgrep -f "$process_pattern" || true)"
    if [[ -n "$pids" ]]; then
      while IFS= read -r pid; do
        [[ -n "$pid" ]] && kill -KILL "$pid" 2>/dev/null || true
      done <<< "$pids"
      sleep 1
      if pgrep -f "$process_pattern" >/dev/null; then
        echo "仍有 Xray 进程运行，未删除配置文件。" >&2
        exit 1
      fi
    fi
  fi

  systemctl reset-failed xray-vless.service >/dev/null 2>&1 || true
  rm -f "$SERVICE_FILE"
  systemctl daemon-reload
  rm -rf "$STATE_DIR" "$CONFIG_DIR"
  rm -f "${XRAY_DIR}/xray"
  echo "已停止并禁用 VLESS 服务，删除配置和 Xray 程序。"
}

case "${1:-install}" in
  install|start)
    install_xray_and_config
    ;;
  status)
    show_status
    ;;
  links|show)
    show_links
    ;;
  restart)
    systemctl restart xray-vless.service
    show_status
    ;;
  uninstall|remove)
    uninstall
    ;;
  help|-h|--help)
    cat <<'EOF'
用法：
  bash vless.sh install       安装（可交互选择协议）
  vlpt=443 bash vless.sh      安装 TCP Reality
  xhpt=8443 bash vless.sh     安装 XHTTP Reality
  vlpt=443 xhpt=8443 bash vless.sh
  uuid=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx bash vless.sh
  reym=www.microsoft.com bash vless.sh
  bash vless.sh status
  bash vless.sh links
  bash vless.sh restart
  bash vless.sh uninstall
EOF
    ;;
  *)
    echo "未知操作：$1" >&2
    exit 1
    ;;
esac
