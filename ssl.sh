#!/bin/sh
if [ -z "${BASH_VERSION:-}" ]; then
  if ! command -v bash >/dev/null 2>&1; then
    if [ ! -r /etc/os-release ]; then
      echo "无法识别系统：缺少 /etc/os-release。" >&2
      exit 1
    fi
    . /etc/os-release
    if [ "${ID:-}" != alpine ]; then
      echo "系统缺少 Bash；请先安装 Bash 后再运行。" >&2
      exit 1
    fi
    if [ "$(id -u)" -ne 0 ]; then
      echo "首次在 Alpine 安装 Bash 请以 root 运行。" >&2
      exit 1
    fi
    apk add --no-cache bash
  fi
  exec bash "$0" "$@"
fi

set -Eeuo pipefail

die() {
  echo "$*" >&2
  exit 1
}

require_root() {
  [[ $EUID -eq 0 ]] || die "请以 root 运行。"
}

detect_platform() {
  [[ -r /etc/os-release ]] || die "无法识别系统：缺少 /etc/os-release。"
  # shellcheck disable=SC1091
  source /etc/os-release

  case "${ID:-}" in
    alpine)
      PLATFORM="alpine"
      NGINX_AVAILABLE="/etc/nginx/http.d"
      NGINX_ENABLED="/etc/nginx/http.d"
      ;;
    debian)
      DEBIAN_MAJOR="${VERSION_ID%%.*}"
      [[ "$DEBIAN_MAJOR" =~ ^[0-9]+$ ]] &&
        (( DEBIAN_MAJOR >= 12 )) ||
        die "仅支持 Debian 12 及以上版本。"
      PLATFORM="debian"
      NGINX_AVAILABLE="/etc/nginx/sites-available"
      NGINX_ENABLED="/etc/nginx/sites-enabled"
      ;;
    *)
      die "不支持的系统：${PRETTY_NAME:-${ID:-unknown}}（仅支持 Alpine 和 Debian 12+）。"
      ;;
  esac
}

install_dependencies() {
  if [[ "$PLATFORM" == "alpine" ]]; then
    apk add --no-cache nginx nginx-openrc certbot certbot-dns-cloudflare busybox-openrc
  else
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y nginx certbot python3-certbot-dns-cloudflare
  fi

  mkdir -p "$NGINX_AVAILABLE" "$NGINX_ENABLED"
  if [[ "$PLATFORM" == "alpine" ]]; then
    grep -Eq 'include[[:space:]]+/etc/nginx/http\.d/\*\.conf;' /etc/nginx/nginx.conf ||
      die "Nginx 未加载 /etc/nginx/http.d/*.conf，拒绝写入未生效的站点配置。"
  else
    grep -Eq 'include[[:space:]]+/etc/nginx/sites-enabled/\*;' /etc/nginx/nginx.conf ||
      die "Nginx 未加载 /etc/nginx/sites-enabled/*，拒绝写入未生效的站点配置。"
  fi
}

install_certbot_dependencies() {
  if [[ "$PLATFORM" == "alpine" ]]; then
    apk add --no-cache certbot certbot-dns-cloudflare busybox-openrc
  else
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y certbot python3-certbot-dns-cloudflare
  fi
}

nginx_reload_if_running() {
  if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet nginx; then
      systemctl reload nginx
    fi
  elif command -v rc-service >/dev/null 2>&1; then
    if rc-service nginx status >/dev/null 2>&1; then
      rc-service nginx reload || nginx -s reload
    fi
  fi
}

remove_domain() {
  local domain="$1" path
  local -a paths=()

  paths=(
    "/etc/nginx/sites-enabled/$domain.conf"*
    "/etc/nginx/sites-available/$domain.conf"*
    "/etc/nginx/http.d/$domain.conf"*
  )
  for path in "${paths[@]}"; do
    [[ -e "$path" || -L "$path" ]] || continue
    rm -f -- "$path"
  done

  if command -v certbot >/dev/null 2>&1 &&
     [[ -f "/etc/letsencrypt/renewal/$domain.conf" ]]; then
    if ! printf 'y\n' | certbot delete --cert-name "$domain"; then
      echo "警告：Certbot 删除失败，继续清理该域名对应的证书文件。" >&2
    fi
  fi
  rm -f -- "/etc/letsencrypt/renewal/$domain.conf"
  rm -rf -- "/etc/letsencrypt/live/$domain" "/etc/letsencrypt/archive/$domain"

  local -a renewal_files=()
  shopt -s nullglob
  renewal_files=(/etc/letsencrypt/renewal/*.conf)
  shopt -u nullglob

  if (( ${#renewal_files[@]} == 0 )); then
    rm -f /etc/letsencrypt/renewal-hooks/deploy/reload-nginx
    rm -f /etc/periodic/daily/ss-certbot-renew
    rmdir /etc/letsencrypt/renewal-hooks/deploy /etc/letsencrypt/renewal-hooks 2>/dev/null || true
  fi

  local credential_referenced=0 renewal_file
  for renewal_file in "${renewal_files[@]}"; do
    if grep -Fq "/root/.secrets/certbot/cloudflare.ini" "$renewal_file"; then
      credential_referenced=1
      break
    fi
  done
  if (( credential_referenced == 0 )); then
    rm -f /root/.secrets/certbot/cloudflare.ini
    rmdir /root/.secrets/certbot /root/.secrets 2>/dev/null || true
  fi

  local other_site=0
  local -a site_files=()
  shopt -s nullglob
  site_files=(
    /etc/nginx/sites-enabled/*.conf
    /etc/nginx/http.d/*.conf
  )
  shopt -u nullglob
  for path in "${site_files[@]}"; do
    [[ "$(basename "$path")" == "00-reject-unknown.conf" ]] && continue
    other_site=1
    break
  done
  if (( other_site == 0 )); then
    for path in \
      /etc/nginx/sites-enabled/00-reject-unknown.conf \
      /etc/nginx/sites-available/00-reject-unknown.conf \
      /etc/nginx/http.d/00-reject-unknown.conf; do
      if [[ -f "$path" ]] &&
         { grep -Fq '# Managed by ssl.sh.' "$path" ||
           { grep -Fq 'ssl_reject_handshake on;' "$path" &&
             grep -Fq 'return 444;' "$path"; }; }; then
        rm -f -- "$path"
      fi
    done
  fi

  if command -v nginx >/dev/null 2>&1; then
    nginx -t
    nginx_reload_if_running
  fi
  echo "已清理：$domain（站点配置、备份和证书；共享配置仅在无其他引用时清理）"
}

if [[ "${1:-}" == "del" ]]; then
  require_root
  detect_platform
  DOMAIN="${2:-}"
  DOMAIN="${DOMAIN,,}"
  DOMAIN="${DOMAIN%.}"
  if [[ ! "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]]; then
    echo "用法：bash ssl.sh del 完整域名" >&2
    echo "例如：bash ssl.sh del rsshub.web.xyz" >&2
    exit 2
  fi
  remove_domain "$DOMAIN"
  exit 0
fi

usage() {
  cat <<'USAGE'
用法：
  bash ssl.sh -e 邮箱 -d 基础域名 -s 子域名列表 -t CloudflareToken [-p 端口列表]

部署示例：
  bash ssl.sh -e admin@example.com -d web.xyz -s "rsshub,ltv,alist" -p "8073,8080,5244" -t 'CloudflareToken'

仅申请和自动续期证书（不安装或配置 Nginx）：
  bash ssl.sh -e admin@example.com -d web.xyz -s "rsshub,ltv,alist" -t 'CloudflareToken'

删除示例：
  bash ssl.sh del rsshub.web.xyz
  bash ssl.sh del ltv.web.xyz

系统：
  支持 Debian 12+ 和 Alpine。
Alpine 精简系统首次运行时先下载 ssl.sh 到本地，再用 sh 启动；脚本会检查并安装 Bash。
示例：wget -O ssl.sh https://raw.githubusercontent.com/penggan00/ss/main/ssl.sh && sh ssl.sh -h
Bash 可用时也可直接运行：bash -c "$(curl -fsSL https://raw.githubusercontent.com/penggan00/ss/main/ssl.sh)" _ -h

说明：
  -s 和 -p 以逗号分隔；提供 -p 时，子域名和端口数量必须相同。
  例如 rsshub 对 8073，ltv 对 8080，alist 对 5244。
  未提供 -p 时，只申请证书并配置自动续期，不安装或配置 Nginx。
USAGE
}

EMAIL=""
BASE_DOMAIN=""
SUBDOMAINS=""
APP_PORTS=""
CF_API_TOKEN=""

while getopts ":e:d:s:p:t:h" opt; do
  case "$opt" in
    e) EMAIL="$OPTARG" ;;
    d) BASE_DOMAIN="$OPTARG" ;;
    s) SUBDOMAINS="$OPTARG" ;;
    p) APP_PORTS="$OPTARG" ;;
    t) CF_API_TOKEN="$OPTARG" ;;
    h) usage; exit 0 ;;
    :)
      echo "参数 -$OPTARG 缺少值。" >&2
      usage >&2
      exit 2
      ;;
    \?)
      echo "未知参数：-$OPTARG" >&2
      usage >&2
      exit 2
      ;;
  esac
done

require_root
detect_platform

if [[ -z "$EMAIL" || -z "$BASE_DOMAIN" || -z "$SUBDOMAINS" ||
      -z "$CF_API_TOKEN" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "$EMAIL" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]; then
  echo "邮箱格式不正确。" >&2
  exit 1
fi

BASE_DOMAIN="${BASE_DOMAIN,,}"
BASE_DOMAIN="${BASE_DOMAIN%.}"

if [[ ! "$BASE_DOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]]; then
  echo "主域名格式不正确：$BASE_DOMAIN" >&2
  exit 1
fi

if [[ "$SUBDOMAINS" == ,* || "$SUBDOMAINS" == *, || "$SUBDOMAINS" == *,,* ]]; then
  echo "子域名列表不能包含空项目。" >&2
  exit 2
fi

IFS=',' read -ra SUBDOMAIN_LIST <<< "$SUBDOMAINS"
CERT_ONLY=0
if [[ -n "$APP_PORTS" ]]; then
  if [[ "$APP_PORTS" == ,* || "$APP_PORTS" == *, || "$APP_PORTS" == *,,* ]]; then
    echo "端口列表不能包含空项目。" >&2
    exit 2
  fi
  IFS=',' read -ra APP_PORT_LIST <<< "$APP_PORTS"
  if (( ${#SUBDOMAIN_LIST[@]} != ${#APP_PORT_LIST[@]} )); then
    echo "子域名数量与端口数量必须一致。" >&2
    exit 2
  fi
else
  CERT_ONLY=1
fi

if [[ ! "$CF_API_TOKEN" =~ ^[A-Za-z0-9_-]+$ ]]; then
  echo "Cloudflare API Token 格式不正确。" >&2
  exit 1
fi

for i in "${!SUBDOMAIN_LIST[@]}"; do
  SUBDOMAIN="${SUBDOMAIN_LIST[$i],,}"
  SUBDOMAIN="${SUBDOMAIN//[[:space:]]/}"

  if [[ ! "$SUBDOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)(\.([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?))*$ ]]; then
    echo "子域名格式不正确：$SUBDOMAIN" >&2
    exit 1
  fi

  if (( CERT_ONLY == 0 )); then
    APP_PORT="${APP_PORT_LIST[$i]}"
    APP_PORT="${APP_PORT//[[:space:]]/}"
    if [[ ! "$APP_PORT" =~ ^[0-9]+$ ]]; then
      echo "端口格式不正确：$APP_PORT" >&2
      exit 1
    fi
    APP_PORT_NUMBER=$((10#$APP_PORT))
    if (( APP_PORT_NUMBER < 1 || APP_PORT_NUMBER > 65535 )); then
      echo "端口格式不正确：$APP_PORT" >&2
      exit 1
    fi
    APP_PORT_LIST[$i]="$APP_PORT_NUMBER"
  fi

  SUBDOMAIN_LIST[$i]="$SUBDOMAIN"
done

if (( CERT_ONLY == 1 )); then
  install_certbot_dependencies
else
  install_dependencies
fi

CF_CREDENTIAL_DIR="/root/.secrets/certbot"
CF_CREDENTIAL="$CF_CREDENTIAL_DIR/cloudflare.ini"
install -d -m 700 "$CF_CREDENTIAL_DIR"
umask 077
printf 'dns_cloudflare_api_token = %s\n' "$CF_API_TOKEN" > "$CF_CREDENTIAL"
chmod 600 "$CF_CREDENTIAL"
unset CF_API_TOKEN

obtain_certificate() {
  local domain="$1"
  local cert_dir="/etc/letsencrypt/live/$domain"

  if [[ -s "$cert_dir/fullchain.pem" && -s "$cert_dir/privkey.pem" ]]; then
    echo "检测到现有证书，跳过申请：$domain"
  else
    certbot certonly \
      --non-interactive \
      --agree-tos \
      --email "$EMAIL" \
      --authenticator dns-cloudflare \
      --dns-cloudflare-credentials "$CF_CREDENTIAL" \
      --dns-cloudflare-propagation-seconds 30 \
      --cert-name "$domain" \
      --domain "$domain"
  fi

  if [[ ! -s "$cert_dir/fullchain.pem" || ! -s "$cert_dir/privkey.pem" ]]; then
    echo "证书文件不存在：$domain" >&2
    exit 1
  fi
}

if (( CERT_ONLY == 1 )); then
  for SUBDOMAIN in "${SUBDOMAIN_LIST[@]}"; do
    DOMAIN="$SUBDOMAIN.$BASE_DOMAIN"
    echo
    echo "准备申请证书：$DOMAIN"
    obtain_certificate "$DOMAIN"
    echo "证书就绪：$DOMAIN"
  done

  if [[ "$PLATFORM" == "alpine" ]]; then
    install -d -m 755 /etc/periodic/daily
    cat > /etc/periodic/daily/ss-certbot-renew <<'CRON'
#!/bin/sh
exec certbot renew
CRON
    chmod 755 /etc/periodic/daily/ss-certbot-renew
    rc-update add crond default
    rc-service crond start
    echo "自动续签：/etc/periodic/daily/ss-certbot-renew（OpenRC crond）"
  else
    systemctl enable --now certbot.timer
    echo "自动续签：certbot.timer"
  fi

  echo
  echo "证书凭据： $CF_CREDENTIAL"
  exit 0
fi

if [[ "$PLATFORM" == "debian" && -L /etc/nginx/sites-enabled/default ]]; then
  rm -f /etc/nginx/sites-enabled/default
fi

if [[ "$PLATFORM" == "alpine" ]]; then
  DEFAULT_AVAILABLE="/etc/nginx/http.d/00-reject-unknown.conf"
  DEFAULT_ENABLED="$DEFAULT_AVAILABLE"
else
  DEFAULT_AVAILABLE="/etc/nginx/sites-available/00-reject-unknown.conf"
  DEFAULT_ENABLED="/etc/nginx/sites-enabled/00-reject-unknown.conf"
fi

cat > "$DEFAULT_AVAILABLE" <<'NGINX'
# Managed by ssl.sh.
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 444;
}

server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    server_name _;
    ssl_reject_handshake on;
}
NGINX

if [[ "$PLATFORM" == "debian" ]]; then
  ln -sfn "$DEFAULT_AVAILABLE" "$DEFAULT_ENABLED"
fi

for i in "${!SUBDOMAIN_LIST[@]}"; do
  SUBDOMAIN="${SUBDOMAIN_LIST[$i]}"
  APP_PORT="${APP_PORT_LIST[$i]}"

  DOMAIN="$SUBDOMAIN.$BASE_DOMAIN"
  CERT_DIR="/etc/letsencrypt/live/$DOMAIN"
  SITE_AVAILABLE="$NGINX_AVAILABLE/$DOMAIN.conf"
  SITE_ENABLED="$NGINX_ENABLED/$DOMAIN.conf"

  echo
  echo "准备部署："
  echo "  域名：$DOMAIN"
  echo "  反代：http://127.0.0.1:$APP_PORT"

  obtain_certificate "$DOMAIN"

  if [[ -f "$SITE_AVAILABLE" ]]; then
    BACKUP="$SITE_AVAILABLE.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$SITE_AVAILABLE" "$BACKUP"
    echo "已备份旧站点配置：$BACKUP"
  fi

  cat > "$SITE_AVAILABLE" <<NGINX
# Managed by ssl.sh.
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;

    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name $DOMAIN;

    ssl_certificate     $CERT_DIR/fullchain.pem;
    ssl_certificate_key $CERT_DIR/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;
    client_max_body_size 100m;
    client_body_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:$APP_PORT;
        proxy_http_version 1.1;

        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";

        proxy_buffering off;
        proxy_request_buffering off;
        proxy_set_header Range \$http_range;
        proxy_set_header If-Range \$http_if_range;

        proxy_connect_timeout 10s;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
NGINX

  if [[ "$PLATFORM" == "debian" ]]; then
    ln -sfn "$SITE_AVAILABLE" "$SITE_ENABLED"
  fi
  echo "部署完成： https://$DOMAIN -> http://127.0.0.1:$APP_PORT"
done

install -d -m 755 /etc/letsencrypt/renewal-hooks/deploy
cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx <<'HOOK'
#!/bin/sh
set -e
nginx -t
if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
  systemctl reload nginx
elif command -v rc-service >/dev/null 2>&1; then
  rc-service nginx reload || nginx -s reload
else
  nginx -s reload
fi
HOOK
chmod 755 /etc/letsencrypt/renewal-hooks/deploy/reload-nginx

nginx -t
if [[ "$PLATFORM" == "alpine" ]]; then
  rc-update add nginx default
  if rc-service nginx status >/dev/null 2>&1; then
    rc-service nginx reload || nginx -s reload
  else
    rc-service nginx start
  fi
  install -d -m 755 /etc/periodic/daily
  cat > /etc/periodic/daily/ss-certbot-renew <<'CRON'
#!/bin/sh
exec certbot renew
CRON
  chmod 755 /etc/periodic/daily/ss-certbot-renew
  rc-update add crond default
  rc-service crond start
else
  systemctl enable --now nginx
  systemctl reload nginx
  systemctl enable --now certbot.timer
  echo "自动续签：certbot.timer"
fi

echo
echo "证书凭据： $CF_CREDENTIAL"
if [[ "$PLATFORM" == "alpine" ]]; then
  echo "自动续签：/etc/periodic/daily/ss-certbot-renew（OpenRC crond）"
fi