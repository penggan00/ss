if grep -Fq "if wg | grep -q 'warp'; then" /etc/wireguard/keepalive.sh; then
  cp -a /etc/wireguard/keepalive.sh "/etc/wireguard/keepalive.sh.bak.$(date +%Y%m%d%H%M%S)" &&
  sed -i "s|if wg .*grep -q 'warp'; then|if [ -s /etc/wireguard/warp.conf ]; then|" /etc/wireguard/keepalive.sh &&
  grep -n -A2 -B2 'warp.conf' /etc/wireguard/keepalive.sh &&
  rc-service warp-keepalive restart &&
  rc-service warp-keepalive status
else
  echo "未找到预期的原始判断，未修改文件。"
fi