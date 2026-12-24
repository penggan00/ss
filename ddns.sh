#!/bin/sh

set -u

SCRIPT_URL="https://raw.githubusercontent.com/penggan00/ss/main/ddns.sh"
INSTALL_PATH="/usr/local/bin/ddns.sh"
CONFIG_PATH="/etc/cf-ddns.env"
STATE_PATH="/etc/cf-ddns.state"
LOG_PATH="/var/log/cf-ddns.log"

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

fail() {
    log "错误：$*"
    exit 1
}

detect_system() {
    if [ -f /etc/openwrt_release ]; then
        printf '%s\n' openwrt
    elif [ -f /etc/alpine-release ]; then
        printf '%s\n' alpine
    elif [ -f /etc/debian_version ]; then
        printf '%s\n' debian
    else
        printf '%s\n' generic
    fi
}

SYS_TYPE=$(detect_system)
RUN_ONLY=0
HAVE_CONFIG_ARGS=0
FORCE_IPV6_SET=0
FORCE_IPV6_MODE=both
if [ -n "${CF_KEY:-}${DOMAIN:-}${SUB:-}" ]; then
    HAVE_CONFIG_ARGS=1
fi
if [ -n "${FORCE_IPV6:-}" ]; then
    FORCE_IPV6_SET=1
    case "${FORCE_IPV6}" in
        0) FORCE_IPV6_MODE=ipv4 ;;
        1) FORCE_IPV6_MODE=ipv6 ;;
        ""|both|dual) FORCE_IPV6_MODE=both ;;
        *) fail "FORCE_IPV6 只能是 0、1 或省略" ;;
    esac
fi

set_config_value() {
    config_name=$1
    config_value=$2
    HAVE_CONFIG_ARGS=1
    case "$config_name" in
        CF_KEY) CF_KEY=$config_value ;;
        DOMAIN) DOMAIN=$config_value ;;
        SUB) SUB=$config_value ;;
        CF_PROXY) CF_PROXY=$config_value ;;
        CF_TTL) CF_TTL=$config_value ;;
        FORCE_IPV6)
            FORCE_IPV6_SET=1
            case "$config_value" in
                0) FORCE_IPV6_MODE=ipv4 ;;
                1) FORCE_IPV6_MODE=ipv6 ;;
                ""|both|dual) FORCE_IPV6_MODE=both ;;
                *) fail "FORCE_IPV6 只能是 0、1 或省略" ;;
            esac
            ;;
        *) fail "不支持的参数：$config_name" ;;
    esac
}

for arg in "$@"; do
    case "$arg" in
        --update) RUN_ONLY=1 ;;
        --help|-h)
            cat <<'EOF'
Cloudflare DDNS 安装/更新脚本

安装并立即更新（子域名可用逗号分隔）：
  bash <(curl -fsSL https://raw.githubusercontent.com/penggan00/ss/main/ddns.sh) \
    CF_KEY=... DOMAIN=example.com SUB=home,www CF_PROXY=0 CF_TTL=60

更新已保存的配置：
  /usr/local/bin/ddns.sh --update

可选参数：
  FORCE_IPV6=0：仅更新 IPv4（A）
  FORCE_IPV6=1：仅更新 IPv6（AAAA）
  省略 FORCE_IPV6：同时更新 IPv4（A）和 IPv6（AAAA）
CF_PROXY=1、CF_TTL=auto

脚本会将最后成功同步的 IP 状态保存在 /etc/cf-ddns.state。
IP 和配置均未变化时跳过 Cloudflare API 请求。
EOF
            exit 0
            ;;
        *=*) set_config_value "${arg%%=*}" "${arg#*=}" ;;
        *) fail "无法识别的参数：$arg（请使用 NAME=VALUE 格式）" ;;
    esac
done

if [ "$RUN_ONLY" -eq 1 ] || [ "$HAVE_CONFIG_ARGS" -eq 0 ]; then
    [ -r "$CONFIG_PATH" ] || fail "找不到配置文件 $CONFIG_PATH；请先运行安装命令并提供 CF_KEY、DOMAIN、SUB"
    set -a
    . "$CONFIG_PATH"
    set +a
    if [ "$FORCE_IPV6_SET" -eq 0 ]; then
        case "${FORCE_IPV6:-}" in
            1) FORCE_IPV6_MODE=ipv6 ;;
            0) FORCE_IPV6_MODE=ipv4 ;;
            ""|both|dual) FORCE_IPV6_MODE=both ;;
        esac
    fi
fi

: "${CF_KEY:=}"
: "${DOMAIN:=}"
: "${SUB:=}"
: "${CF_PROXY:=0}"
: "${CF_TTL:=auto}"
[ -n "$CF_KEY" ] || fail "CF_KEY 不能为空"
[ -n "$DOMAIN" ] || fail "DOMAIN 不能为空"
[ -n "$SUB" ] || fail "SUB 不能为空"

printf '%s\n' "$DOMAIN" | grep -Eq '^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$' ||
    fail "DOMAIN 格式不正确，必须是完整域名"
case "$CF_PROXY" in 0|1) ;; *) fail "CF_PROXY 只能是 0 或 1" ;; esac
case "$CF_TTL" in
    auto|AUTO|"") CF_TTL=1 ;;
    *[!0-9]*) fail "CF_TTL 必须是数字或 auto" ;;
    0) fail "CF_TTL 必须大于 0" ;;
esac
if [ "$CF_PROXY" = "1" ]; then
    CF_TTL=1
fi

quote_value() {
    printf '%s' "$1" | sed "s/'/'\\\\''/g"
}

write_config() {
    umask 077
    case "$FORCE_IPV6_MODE" in
        ipv4) FORCE_IPV6_VALUE=0 ;;
        ipv6) FORCE_IPV6_VALUE=1 ;;
        both) FORCE_IPV6_VALUE="" ;;
    esac
    {
        printf "CF_KEY='%s'\n" "$(quote_value "$CF_KEY")"
        printf "DOMAIN='%s'\n" "$(quote_value "$DOMAIN")"
        printf "SUB='%s'\n" "$(quote_value "$SUB")"
        printf "CF_PROXY='%s'\n" "$(quote_value "$CF_PROXY")"
        printf "CF_TTL='%s'\n" "$(quote_value "$CF_TTL")"
        printf "FORCE_IPV6='%s'\n" "$(quote_value "$FORCE_IPV6_VALUE")"
    } > "$CONFIG_PATH.tmp" || fail "无法写入配置文件"
    chmod 600 "$CONFIG_PATH.tmp" || fail "无法设置配置文件权限"
    mv "$CONFIG_PATH.tmp" "$CONFIG_PATH" || fail "无法保存配置文件"
}

ensure_curl() {
    command -v curl >/dev/null 2>&1 && return 0
    log "未找到 curl，尝试使用系统包管理器安装..."
    case "$SYS_TYPE" in
        openwrt)
            if command -v opkg >/dev/null 2>&1; then
                opkg update && opkg install curl
            elif command -v apk >/dev/null 2>&1; then
                apk update && apk add curl
            else
                return 1
            fi
            ;;
        alpine)
            command -v apk >/dev/null 2>&1 && apk update && apk add curl
            ;;
        debian|generic)
            if command -v apt-get >/dev/null 2>&1; then
                apt-get update && apt-get install -y curl
            elif command -v apt >/dev/null 2>&1; then
                apt update && apt install -y curl
            else
                return 1
            fi
            ;;
    esac
    command -v curl >/dev/null 2>&1
}

install_self() {
    mkdir -p "$(dirname "$INSTALL_PATH")" || fail "无法创建安装目录"
    source_path=$0
    if [ -f "$source_path" ] && [ -r "$source_path" ] && [ "$source_path" != "$INSTALL_PATH" ]; then
        cp "$source_path" "$INSTALL_PATH" || fail "无法安装脚本"
    else
        curl -fsSL "$SCRIPT_URL" -o "$INSTALL_PATH" || fail "无法从 GitHub 下载脚本"
    fi
    chmod 755 "$INSTALL_PATH" || fail "无法设置脚本权限"
}

setup_cron() {
    cron_file=/etc/crontabs/root
    tmp_file="${cron_file}.tmp"

    mkdir -p /etc/crontabs || fail "无法创建 cron 配置目录"
    touch "$cron_file" || fail "无法创建 cron 配置文件"

    awk -v task="$INSTALL_PATH --update" \
        'index($0, task) == 0 { print }' "$cron_file" > "$tmp_file" ||
        fail "无法更新 cron 配置"

    printf '*/10 * * * * %s --update >/dev/null 2>&1\n' "$INSTALL_PATH" >> "$tmp_file" ||
        fail "无法写入 cron 配置"

    chmod 600 "$tmp_file" || fail "无法设置 cron 配置权限"
    mv "$tmp_file" "$cron_file" || fail "无法替换 cron 配置"

    if [ -x /etc/init.d/cron ]; then
        /etc/init.d/cron enable >/dev/null 2>&1 || true
        /etc/init.d/cron restart >/dev/null 2>&1 || /etc/init.d/cron start >/dev/null 2>&1 || true
    elif [ -x /etc/init.d/crond ]; then
        /etc/init.d/crond start >/dev/null 2>&1 || true
        command -v rc-update >/dev/null 2>&1 && rc-update add crond default >/dev/null 2>&1 || true
    fi
}

setup_autostart() {
    case "$SYS_TYPE" in
        openwrt)
            cat > /etc/init.d/cf-ddns <<'EOF'
#!/bin/sh /etc/rc.common
START=99
start() {
    (sleep 30; /usr/local/bin/ddns.sh --update) >> /var/log/cf-ddns.log 2>&1 &
}
EOF
            chmod 755 /etc/init.d/cf-ddns
            /etc/init.d/cf-ddns enable || fail "无法启用 OpenWrt 开机启动"
            mkdir -p /etc/hotplug.d/iface || fail "无法创建 OpenWrt hotplug 目录"
            cat > /etc/hotplug.d/iface/99-cf-ddns <<'EOF'
#!/bin/sh
[ "$ACTION" = "ifup" ] || [ "$ACTION" = "update" ] || exit 0
(sleep 20; /usr/local/bin/ddns.sh --update) >> /var/log/cf-ddns.log 2>&1 &
EOF
            chmod 755 /etc/hotplug.d/iface/99-cf-ddns
            setup_cron
            ;;
        debian)
            if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
                cat > /etc/systemd/system/cf-ddns.service <<'EOF'
[Unit]
Description=Cloudflare DDNS update
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/ddns.sh --update
EOF
                cat > /etc/systemd/system/cf-ddns.timer <<'EOF'
[Unit]
Description=Run Cloudflare DDNS periodically

[Timer]
OnBootSec=2min
OnUnitActiveSec=10min
RandomizedDelaySec=30
Unit=cf-ddns.service

[Install]
WantedBy=timers.target
EOF
                systemctl daemon-reload || fail "systemd 配置重载失败"
                systemctl enable --now cf-ddns.timer || fail "无法启用 DDNS 定时器"
            else
                setup_cron
            fi
            ;;
        alpine|generic)
            setup_cron
            if [ -x /etc/init.d/local ]; then
                mkdir -p /etc/local.d
                cat > /etc/local.d/cf-ddns.start <<'EOF'
#!/bin/sh
(sleep 30; /usr/local/bin/ddns.sh --update) >> /var/log/cf-ddns.log 2>&1 &
EOF
                chmod 755 /etc/local.d/cf-ddns.start
                command -v rc-update >/dev/null 2>&1 && rc-update add local default >/dev/null 2>&1 || true
            fi
            ;;
    esac
}

is_public_ipv4() {
    case "$1" in
        ''|10.*|127.*|169.254.*|192.168.*|100.64.*|100.65.*|100.66.*|100.67.*|100.68.*|100.69.*|100.7[0-9].*|100.8[0-9].*|100.9[0-9].*|100.1[01][0-9].*|100.12[0-7].*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) return 1 ;;
        *) return 0 ;;
    esac
}

is_public_ipv6() {
    case "$(printf '%s' "$1" | tr 'A-F' 'a-f')" in
        2???*:*)
            case "$(printf '%s' "$1" | tr 'A-F' 'a-f')" in
                2001:db8:*) return 1 ;;
                *) return 0 ;;
            esac
            ;;
        3???*:*) return 0 ;;
        *) return 1 ;;
    esac
}

get_ipv4() {
    curl -fsS --connect-timeout 10 -4 https://api.ipify.org 2>/dev/null | tr -d '\r\n'
}

get_ipv6() {
    if [ "$SYS_TYPE" = "openwrt" ]; then
        route_devices=$(ip -6 route show default 2>/dev/null |
            awk '{for (i = 1; i <= NF; i++) if ($i == "dev") {print $(i + 1); break}}')
        devices="$route_devices pppoe-wan wan wan6"
        all_devices=$(ip -o link show 2>/dev/null | awk -F': ' '{print $2}' | sed 's/@.*//')
        for device in $devices $all_devices; do
            [ -n "$device" ] || continue
            address=$(ip -6 addr show dev "$device" 2>/dev/null |
                awk '$1 == "inet6" { for (i = 1; i < NF; i++) if ($i == "scope" && $(i + 1) == "global") { split($2, a, "/"); print a[1] } }')
            for candidate in $address; do
                if is_public_ipv6 "$candidate"; then
                    printf '%s\n' "$candidate"
                    return 0
                fi
            done
        done
    fi

    for service in https://api64.ipify.org https://ipv6.icanhazip.com https://v6.ident.me; do
        address=$(curl -fsS --connect-timeout 10 -6 "$service" 2>/dev/null | tr -d '\r\n' || true)
        if is_public_ipv6 "$address"; then
            printf '%s\n' "$address"
            return 0
        fi
    done
    return 1
}

api_get() {
    curl -fsS --connect-timeout 10 "$1" \
        -H "Authorization: Bearer $CF_KEY" \
        -H "Content-Type: application/json"
}

update_record() {
    full_domain=$1
    record_ip=$2
    record_type=$3
    record_response=$(api_get "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records?type=$record_type&name=$full_domain") ||
        fail "读取 $full_domain DNS 记录失败"
    record_id=$(printf '%s' "$record_response" | grep -o '"id":"[^"]*"' | head -n 1 | sed 's/^"id":"//;s/"$//')
    data=$(printf '{"type":"%s","name":"%s","content":"%s","ttl":%s,"proxied":%s}' \
        "$record_type" "$full_domain" "$record_ip" "$CF_TTL" "$PROXY")
    if [ -n "$record_id" ]; then
        response=$(curl -fsS --connect-timeout 10 -X PUT \
            "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records/$record_id" \
            -H "Authorization: Bearer $CF_KEY" -H "Content-Type: application/json" -d "$data") ||
            fail "更新 $full_domain 失败"
    else
        response=$(curl -fsS --connect-timeout 10 -X POST \
            "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records" \
            -H "Authorization: Bearer $CF_KEY" -H "Content-Type: application/json" -d "$data") ||
            fail "创建 $full_domain 失败"
    fi
    if printf '%s' "$response" | grep -q '"success":true'; then
        log "已更新 $full_domain -> $record_ip ($record_type)"
    else
        error_message=$(printf '%s' "$response" | grep -o '"message":"[^"]*"' | head -n 1)
        fail "$full_domain 更新失败：${error_message:-Cloudflare API 返回失败}"
    fi
}

write_state() {
    state_tmp="${STATE_PATH}.tmp.$$"
    umask 077
    {
        printf 'CONFIG=%s\n' "$CURRENT_CONFIG"
        printf 'IPV4=%s\n' "$CACHE_IPV4"
        printf 'IPV6=%s\n' "$CACHE_IPV6"
    } > "$state_tmp" || fail "无法写入本地状态缓存"
    chmod 600 "$state_tmp" || fail "无法设置状态缓存权限"
    mv "$state_tmp" "$STATE_PATH" || fail "无法保存本地状态缓存"
}

run_update() {
    command -v curl >/dev/null 2>&1 || fail "找不到 curl"
    if [ "$CF_PROXY" = "1" ]; then
        PROXY=true
    else
        PROXY=false
    fi

    log "检测系统：$SYS_TYPE；获取公网 IP..."
    IPV4=
    IPV6=

    if [ "$FORCE_IPV6_MODE" = "ipv4" ] || [ "$FORCE_IPV6_MODE" = "both" ]; then
        IPV4=$(get_ipv4 2>/dev/null || true)
        if is_public_ipv4 "$IPV4"; then
            log "使用 A：$IPV4"
        else
            IPV4=
            log "未获取到公网 IPv4"
        fi
    fi

    if [ "$FORCE_IPV6_MODE" = "ipv6" ] || [ "$FORCE_IPV6_MODE" = "both" ]; then
        IPV6=$(get_ipv6 2>/dev/null || true)
        if is_public_ipv6 "$IPV6"; then
            log "使用 AAAA：$IPV6"
        else
            IPV6=
            log "未获取到公网 IPv6"
        fi
    fi

    [ -n "$IPV4" ] || [ -n "$IPV6" ] || fail "无法获取公网 IPv4 或 IPv6 地址"
    [ "$FORCE_IPV6_MODE" != "ipv4" ] || [ -n "$IPV4" ] || fail "无法获取公网 IPv4 地址"
    [ "$FORCE_IPV6_MODE" != "ipv6" ] || [ -n "$IPV6" ] || fail "无法获取公网 IPv6 地址"

    CURRENT_CONFIG=$(printf '%s\n' "$DOMAIN" "$SUB" "$CF_PROXY" "$CF_TTL" "$FORCE_IPV6_MODE" |
        cksum | awk '{print $1 ":" $2}') || fail "无法计算本地配置状态"
    CACHE_CONFIG=
    CACHE_IPV4=
    CACHE_IPV6=
    if [ -r "$STATE_PATH" ]; then
        CACHE_CONFIG=$(sed -n 's/^CONFIG=//p' "$STATE_PATH" | head -n 1)
        CACHE_IPV4=$(sed -n 's/^IPV4=//p' "$STATE_PATH" | head -n 1)
        CACHE_IPV6=$(sed -n 's/^IPV6=//p' "$STATE_PATH" | head -n 1)
    fi
    if [ "$CACHE_CONFIG" != "$CURRENT_CONFIG" ]; then
        CACHE_IPV4=
        CACHE_IPV6=
    fi

    NEED_IPV4=0
    NEED_IPV6=0
    if [ -n "$IPV4" ] && [ "$IPV4" != "$CACHE_IPV4" ]; then
        NEED_IPV4=1
    fi
    if [ -n "$IPV6" ] && [ "$IPV6" != "$CACHE_IPV6" ]; then
        NEED_IPV6=1
    fi
    if [ "$NEED_IPV4" -eq 0 ] && [ "$NEED_IPV6" -eq 0 ]; then
        log "公网 IP 未变化，跳过 Cloudflare API 请求"
        return 0
    fi

    old_ifs=$IFS
    IFS=,
    set -f
    set -- $SUB
    set +f
    IFS=$old_ifs
    for sub in "$@"; do
        sub=$(printf '%s' "$sub" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        [ -n "$sub" ] || fail "SUB 中存在空子域名"
        if [ "$sub" != "@" ]; then
            printf '%s\n' "$sub" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$' ||
                fail "子域名格式不正确：$sub"
        fi
    done

    zone_response=$(api_get "https://api.cloudflare.com/client/v4/zones?name=$DOMAIN") ||
        fail "请求 Cloudflare Zone 信息失败"
    ZONE_ID=$(printf '%s' "$zone_response" | grep -o '"id":"[^"]*"' | head -n 1 | sed 's/^"id":"//;s/"$//')
    [ -n "$ZONE_ID" ] || fail "无法获取 Zone ID；请检查 Token 权限和域名"

    if [ "$NEED_IPV4" -eq 1 ]; then
        for sub in "$@"; do
            sub=$(printf '%s' "$sub" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            if [ "$sub" = "@" ]; then
                full_domain=$DOMAIN
            else
                full_domain=$sub.$DOMAIN
            fi
            update_record "$full_domain" "$IPV4" "A"
            sleep 1
        done
        CACHE_CONFIG=$CURRENT_CONFIG
        CACHE_IPV4=$IPV4
        write_state
    fi

    if [ "$NEED_IPV6" -eq 1 ]; then
        for sub in "$@"; do
            sub=$(printf '%s' "$sub" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            if [ "$sub" = "@" ]; then
                full_domain=$DOMAIN
            else
                full_domain=$sub.$DOMAIN
            fi
            update_record "$full_domain" "$IPV6" "AAAA"
            sleep 1
        done
        CACHE_CONFIG=$CURRENT_CONFIG
        CACHE_IPV6=$IPV6
        write_state
    fi
    log "DDNS 更新完成"
}

if [ "$RUN_ONLY" -eq 0 ] && [ "$HAVE_CONFIG_ARGS" -eq 1 ]; then
    [ "$(id -u)" -eq 0 ] || fail "安装服务和保存配置需要 root 权限"
    ensure_curl || fail "无法安装 curl"
    install_self
    write_config
    setup_autostart
    log "已安装：$INSTALL_PATH；配置保存在 $CONFIG_PATH（权限 600）"
fi

run_update
