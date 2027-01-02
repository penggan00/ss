bash -c '
# 检测系统类型
if [ -f /etc/alpine-release ]; then
    OS="alpine"
elif [ -f /etc/debian_version ]; then
    OS="debian"
else
    OS="other"
fi

echo "===== 当前系统: $OS ====="
echo "===== 检查当前状态 ====="
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc 2>/dev/null || true

echo -e "\n===== 检查配置是否有重复 ====="
grep -rE "net\.(core\.default_qdisc|ipv4\.tcp_congestion_control)" /etc/sysctl.conf /etc/sysctl.d/ 2>/dev/null || echo "未找到相关配置"

echo -e "\n===== 开始清理并开启 BBR ====="

# Alpine 特殊处理：加载模块
if [ "$OS" = "alpine" ]; then
    modprobe tcp_bbr 2>/dev/null || true
    # 确保开机加载
    if ! grep -q "tcp_bbr" /etc/modules 2>/dev/null; then
        echo "tcp_bbr" >> /etc/modules
    fi
fi

# 清理所有旧配置（避免重复）
sed -i "/net.core.default_qdisc/d;/net.ipv4.tcp_congestion_control/d" /etc/sysctl.conf 2>/dev/null || true
rm -f /etc/sysctl.d/*bbr* 2>/dev/null || true
find /etc/sysctl.d/ -type f -exec sed -i "/net.core.default_qdisc/d;/net.ipv4.tcp_congestion_control/d" {} \; 2>/dev/null || true

# 写入干净配置
mkdir -p /etc/sysctl.d
echo -e "net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr" > /etc/sysctl.d/99-bbr.conf

# 立即生效
sysctl -w net.core.default_qdisc=fq
sysctl -w net.ipv4.tcp_congestion_control=bbr

echo -e "\n===== 最终验证 ====="
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc
echo "完成（已支持 Debian 12+ 和 Alpine）"
'