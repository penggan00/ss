#!/usr/bin/env bash
set -Eeuo pipefail

DOMAIN="${DOMAIN:-}"
for arg in "$@"; do
    case "$arg" in
        DOMAIN=*)
            DOMAIN="${arg#DOMAIN=}"
            ;;
        *)
            echo "未知参数：$arg" >&2
            echo '用法：bash web.sh DOMAIN="example.com"' >&2
            exit 2
            ;;
    esac
done

DOMAIN="${DOMAIN,,}"
DOMAIN="${DOMAIN%.}"
if [[ ! "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]]; then
    echo "请提供有效的主域名，例如：DOMAIN=\"example.com\"" >&2
    exit 2
fi
export DOMAIN

if [[ $EUID -ne 0 ]]; then
    echo "请以 root 运行。" >&2
    exit 1
fi

AVAILABLE_DIR="/etc/nginx/sites-available"
ENABLED_DIR="/etc/nginx/sites-enabled"
CONF_D_DIR="/etc/nginx/conf.d"

mkdir -p "$AVAILABLE_DIR" "$ENABLED_DIR"

remove_managed_link() {
    local enabled="$1"
    local available="$2"

    if [[ -L "$enabled" ]] && [[ "$(readlink "$enabled")" == "$available" ]]; then
        rm -f -- "$enabled"
    fi
}

site_ready() {
    local domain="$1"
    local available="$AVAILABLE_DIR/$domain.conf"
    local enabled="$ENABLED_DIR/$domain.conf"
    local cert_dir="/etc/letsencrypt/live/$domain"

    if [[ ! -f "$available" ]]; then
        echo "跳过 $domain：本地配置不存在。"
        remove_managed_link "$enabled" "$available"
        return 1
    fi

    if [[ ! -s "$cert_dir/fullchain.pem" || ! -s "$cert_dir/privkey.pem" ]]; then
        echo "跳过 $domain：证书不存在或不完整。"
        remove_managed_link "$enabled" "$available"
        return 1
    fi

    return 0
}

# 只有本地已有配置且证书齐全时，才覆盖更新。
if site_ready "mtv.${DOMAIN}"; then
cat > "$AVAILABLE_DIR/mtv.${DOMAIN}.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name mtv.__BASE_DOMAIN__;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name mtv.__BASE_DOMAIN__;

    ssl_certificate     /etc/letsencrypt/live/mtv.__BASE_DOMAIN__/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/mtv.__BASE_DOMAIN__/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 100m;
    client_body_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:12020;
        proxy_http_version 1.1;

        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        proxy_buffering off;
        proxy_request_buffering off;
        proxy_set_header Range $http_range;
        proxy_set_header If-Range $http_if_range;

        proxy_connect_timeout 10s;
        proxy_read_timeout 7200s;
        proxy_send_timeout 7200s;
    }
}
NGINX
    sed -i "s/__BASE_DOMAIN__/$DOMAIN/g" "$AVAILABLE_DIR/mtv.${DOMAIN}.conf"
    echo "已更新 mtv.${DOMAIN}"
fi

if site_ready "ltv.${DOMAIN}"; then
cat > "$AVAILABLE_DIR/ltv.${DOMAIN}.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name ltv.__BASE_DOMAIN__;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name ltv.__BASE_DOMAIN__;

    ssl_certificate     /etc/letsencrypt/live/ltv.__BASE_DOMAIN__/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/ltv.__BASE_DOMAIN__/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 100m;
    client_body_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:8073;
        proxy_http_version 1.1;

        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        proxy_buffering off;
        proxy_request_buffering off;
        proxy_set_header Range $http_range;
        proxy_set_header If-Range $http_if_range;

        proxy_connect_timeout 10s;
        proxy_read_timeout 7200s;
        proxy_send_timeout 7200s;
    }
}
NGINX
    sed -i "s/__BASE_DOMAIN__/$DOMAIN/g" "$AVAILABLE_DIR/ltv.${DOMAIN}.conf"
    echo "已更新 ltv.${DOMAIN}"
fi

if site_ready "alist.${DOMAIN}"; then
cat > "$AVAILABLE_DIR/alist.${DOMAIN}.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name alist.__BASE_DOMAIN__;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name alist.__BASE_DOMAIN__;

    ssl_certificate     /etc/letsencrypt/live/alist.__BASE_DOMAIN__/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/alist.__BASE_DOMAIN__/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 0;
    client_body_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:5244;
        proxy_http_version 1.1;

        proxy_set_header Host $http_host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        proxy_buffering off;
        proxy_request_buffering off;
        proxy_set_header Range $http_range;
        proxy_set_header If-Range $http_if_range;

        proxy_connect_timeout 10s;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
NGINX
    sed -i "s/__BASE_DOMAIN__/$DOMAIN/g" "$AVAILABLE_DIR/alist.${DOMAIN}.conf"
    echo "已更新 alist.${DOMAIN}"
fi

if site_ready "nz.${DOMAIN}"; then
cat > "$AVAILABLE_DIR/nz.${DOMAIN}.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name nz.__BASE_DOMAIN__;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name nz.__BASE_DOMAIN__;

    ssl_certificate     /etc/letsencrypt/live/nz.__BASE_DOMAIN__/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/nz.__BASE_DOMAIN__/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 50m;
    client_body_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:25774;
        proxy_http_version 1.1;

        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        proxy_buffering off;

        proxy_connect_timeout 10s;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
NGINX
    sed -i "s/__BASE_DOMAIN__/$DOMAIN/g" "$AVAILABLE_DIR/nz.${DOMAIN}.conf"
    echo "已更新 nz.${DOMAIN}"
fi

if site_ready "rsshub.${DOMAIN}"; then
cat > "$AVAILABLE_DIR/rsshub.${DOMAIN}.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name rsshub.__BASE_DOMAIN__;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name rsshub.__BASE_DOMAIN__;

    ssl_certificate     /etc/letsencrypt/live/rsshub.__BASE_DOMAIN__/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/rsshub.__BASE_DOMAIN__/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 100m;
    client_body_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:12004;
        proxy_http_version 1.1;

        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        proxy_buffering off;

        proxy_connect_timeout 10s;
        proxy_read_timeout 300s;
        proxy_send_timeout 300s;
    }
}
NGINX
    sed -i "s/__BASE_DOMAIN__/$DOMAIN/g" "$AVAILABLE_DIR/rsshub.${DOMAIN}.conf"
    echo "已更新 rsshub.${DOMAIN}"
fi

# 启用 sites-available 中已有且证书齐全的当前主域名配置。
# 不删除 conf.d 中的文件，避免误删其他 Nginx 配置。
shopt -s nullglob
for conf in "$AVAILABLE_DIR/"*."$DOMAIN".conf; do
    [[ -f "$conf" ]] || continue

    name="$(basename "$conf")"
    domain="${name%.conf}"
    enabled="$ENABLED_DIR/$name"
    cert_dir="/etc/letsencrypt/live/$domain"

    if [[ ! -s "$cert_dir/fullchain.pem" || ! -s "$cert_dir/privkey.pem" ]]; then
        echo "未启用 $domain：证书不存在或不完整。"
        remove_managed_link "$enabled" "$conf"
        continue
    fi

    ln -sfn "$conf" "$enabled"
done

echo "=== 当前加载的 ${DOMAIN} 相关 server_name ==="
grep -rn "server_name.*${DOMAIN}" \
    "$CONF_D_DIR/" "$ENABLED_DIR/" 2>/dev/null || true

nginx -t
systemctl reload nginx
echo "=== 部署完成 ==="