cat > /tmp/deploy-sites.sh <<'DEPLOY_EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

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
if site_ready "mtv.example.invalid"; then
cat > "$AVAILABLE_DIR/mtv.example.invalid.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name mtv.example.invalid;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name mtv.example.invalid;

    ssl_certificate     /etc/letsencrypt/live/mtv.example.invalid/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/mtv.example.invalid/privkey.pem;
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
    echo "已更新 mtv.example.invalid"
fi

if site_ready "ltv.example.invalid"; then
cat > "$AVAILABLE_DIR/ltv.example.invalid.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name ltv.example.invalid;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name ltv.example.invalid;

    ssl_certificate     /etc/letsencrypt/live/ltv.example.invalid/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/ltv.example.invalid/privkey.pem;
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
    echo "已更新 ltv.example.invalid"
fi

if site_ready "alist.example.invalid"; then
cat > "$AVAILABLE_DIR/alist.example.invalid.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name alist.example.invalid;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name alist.example.invalid;

    ssl_certificate     /etc/letsencrypt/live/alist.example.invalid/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/alist.example.invalid/privkey.pem;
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
    echo "已更新 alist.example.invalid"
fi

if site_ready "nz.example.invalid"; then
cat > "$AVAILABLE_DIR/nz.example.invalid.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name nz.example.invalid;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name nz.example.invalid;

    ssl_certificate     /etc/letsencrypt/live/nz.example.invalid/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/nz.example.invalid/privkey.pem;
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
    echo "已更新 nz.example.invalid"
fi

if site_ready "rsshub.example.invalid"; then
cat > "$AVAILABLE_DIR/rsshub.example.invalid.conf" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name rsshub.example.invalid;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name rsshub.example.invalid;

    ssl_certificate     /etc/letsencrypt/live/rsshub.example.invalid/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/rsshub.example.invalid/privkey.pem;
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
    echo "已更新 rsshub.example.invalid"
fi

# 启用 sites-available 中已有且证书齐全的 example.invalid 配置。
# 不删除 conf.d 中的文件，避免误删其他 Nginx 配置。
shopt -s nullglob
for conf in "$AVAILABLE_DIR"/*.example.invalid.conf; do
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

echo "=== 当前加载的 215155 相关 server_name ==="
grep -rn "server_name.*215155" \
    "$CONF_D_DIR/" "$ENABLED_DIR/" 2>/dev/null || true

nginx -t
systemctl reload nginx
echo "=== 部署完成 ==="
DEPLOY_EOF

bash /tmp/deploy-sites.sh