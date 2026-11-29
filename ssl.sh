#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "${1:-}" == "del" ]]; then
  DOMAIN="${2:-}"
  DOMAIN="${DOMAIN,,}"
  DOMAIN="${DOMAIN%.}"

  if [[ $EUID -ne 0 ]]; then
    echo "删除操作请以 root 运行。" >&2
    exit 1
  fi

  if [[ ! "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]]; then
    echo "用法：bash ssl.sh del 完整域名" >&2
    echo "例如：bash ssl.sh del rsshub.215155.xyz" >&2
    exit 2
  fi

  read -r -p "确认删除站点及证书 $DOMAIN？输入 yes： " CONFIRM
  [[ "$CONFIRM" == "yes" ]] || exit 0

  rm -f "/etc/nginx/sites-enabled/$DOMAIN.conf"
  rm -f "/etc/nginx/sites-available/$DOMAIN.conf"

  if [[ -f "/etc/letsencrypt/renewal/$DOMAIN.conf" ]] &&
     command -v certbot >/dev/null 2>&1; then
    certbot delete --cert-name "$DOMAIN"
  else
    echo "未找到 $DOMAIN 的 Certbot 配置，跳过证书删除。"
  fi

  nginx -t
  systemctl reload nginx
  echo "已删除：$DOMAIN"
  exit 0
fi

usage() {
  cat <<'USAGE'
用法：
  bash ssl.sh -e 邮箱 -d 基础域名 -s 子域名列表 -p 端口列表 -t CloudflareToken

部署示例：
  bash ssl.sh -e admin@example.com -d 215155.xyz -s "rsshub,ltv,alist" -p "8073,8080,5244" -t 'CloudflareToken'

删除示例：
  bash ssl.sh del rsshub.215155.xyz
  bash ssl.sh del ltv.215155.xyz

说明：
  -s 和 -p 以逗号分隔，数量必须相同。
  例如 rsshub 对 8073，ltv 对 8080，alist 对 5244。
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

if [[ $EUID -ne 0 ]]; then
  echo "请以 root 运行。" >&2
  exit 1
fi

if [[ -z "$EMAIL" || -z "$BASE_DOMAIN" || -z "$SUBDOMAINS" ||
      -z "$APP_PORTS" || -z "$CF_API_TOKEN" ]]; then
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

IFS=',' read -ra SUBDOMAIN_LIST <<< "$SUBDOMAINS"
IFS=',' read -ra APP_PORT_LIST <<< "$APP_PORTS"

if (( ${#SUBDOMAIN_LIST[@]} != ${#APP_PORT_LIST[@]} )); then
  echo "子域名数量与端口数量必须一致。" >&2
  exit 2
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y nginx certbot python3-certbot-dns-cloudflare

CF_CREDENTIAL_DIR="/root/.secrets/certbot"
CF_CREDENTIAL="$CF_CREDENTIAL_DIR/cloudflare.ini"
install -d -m 700 "$CF_CREDENTIAL_DIR"
umask 077
printf 'dns_cloudflare_api_token = %s\n' "$CF_API_TOKEN" > "$CF_CREDENTIAL"
chmod 600 "$CF_CREDENTIAL"
unset CF_API_TOKEN

# 移除 Debian 默认站点链接。
if [[ -L /etc/nginx/sites-enabled/default ]]; then
  rm -f /etc/nginx/sites-enabled/default
fi

# 创建拒绝未知域名的默认配置。
DEFAULT_AVAILABLE="/etc/nginx/sites-available/00-reject-unknown.conf"
DEFAULT_ENABLED="/etc/nginx/sites-enabled/00-reject-unknown.conf"

cat > "$DEFAULT_AVAILABLE" <<'NGINX'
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

ln -sfn "$DEFAULT_AVAILABLE" "$DEFAULT_ENABLED"

# 部署每个子域名。
for i in "${!SUBDOMAIN_LIST[@]}"; do
  SUBDOMAIN="${SUBDOMAIN_LIST[$i],,}"
  APP_PORT="${APP_PORT_LIST[$i]}"

  SUBDOMAIN="${SUBDOMAIN//[[:space:]]/}"
  APP_PORT="${APP_PORT//[[:space:]]/}"

  if [[ ! "$SUBDOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)(\.([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?))*$ ]]; then
    echo "子域名格式不正确：$SUBDOMAIN" >&2
    exit 1
  fi

  if [[ ! "$APP_PORT" =~ ^[0-9]+$ ]] ||
     (( APP_PORT < 1 || APP_PORT > 65535)); then
    echo "端口格式不正确：$APP_PORT" >&2
    exit 1
  fi

  DOMAIN="$SUBDOMAIN.$BASE_DOMAIN"
  CERT_DIR="/etc/letsencrypt/live/$DOMAIN"
  SITE_AVAILABLE="/etc/nginx/sites-available/$DOMAIN.conf"
  SITE_ENABLED="/etc/nginx/sites-enabled/$DOMAIN.conf"

  echo
  echo "准备部署："
  echo "  域名：$DOMAIN"
  echo "  反代：http://127.0.0.1:$APP_PORT"

  if [[ -s "$CERT_DIR/fullchain.pem" && -s "$CERT_DIR/privkey.pem" ]]; then
    echo "检测到现有证书，跳过申请：$DOMAIN"
  else
    certbot certonly \
      --non-interactive \
      --agree-tos \
      --email "$EMAIL" \
      --authenticator dns-cloudflare \
      --dns-cloudflare-credentials "$CF_CREDENTIAL" \
      --dns-cloudflare-propagation-seconds 30 \
      --domain "$DOMAIN"
  fi

  if [[ ! -s "$CERT_DIR/fullchain.pem" || ! -s "$CERT_DIR/privkey.pem" ]]; then
    echo "证书文件不存在：$DOMAIN" >&2
    exit 1
  fi

  if [[ -f "$SITE_AVAILABLE" ]]; then
    BACKUP="$SITE_AVAILABLE.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$SITE_AVAILABLE" "$BACKUP"
    echo "已备份旧站点配置：$BACKUP"
  fi

  cat > "$SITE_AVAILABLE" <<NGINX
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

  ln -sfn "$SITE_AVAILABLE" "$SITE_ENABLED"
  echo "部署完成： https://$DOMAIN -> http://127.0.0.1:$APP_PORT"
done

# 配置续签后自动重载 Nginx。
install -d -m 755 /etc/letsencrypt/renewal-hooks/deploy
cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx <<'HOOK'
#!/bin/sh
/usr/sbin/nginx -t && /bin/systemctl reload nginx
HOOK
chmod 755 /etc/letsencrypt/renewal-hooks/deploy/reload-nginx

nginx -t
systemctl enable --now nginx
systemctl reload nginx

if systemctl list-unit-files certbot.timer --no-legend 2>/dev/null |
   grep -q certbot.timer; then
  systemctl enable --now certbot.timer
fi

echo
echo "测试自动续签流程……"
if certbot renew --dry-run; then
  echo "续签演练成功。"
else
  echo "警告：续签演练失败，请检查 Certbot 输出。" >&2
fi

echo
echo "证书凭据： $CF_CREDENTIAL"
echo "自动续签： certbot.timer"