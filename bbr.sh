bash -c '
echo "===== 检查当前状态 ====="
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc

echo -e "\n===== 检查配置文件是否有重复 ====="
grep -E "net\.(core\.default_qdisc|ipv4\.tcp_congestion_control)" /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null || echo "未找到相关配置"

echo -e "\n===== 开始清理并开启 BBR ====="
# 清理所有相关配置
sudo sed -i "/net.core.default_qdisc/d;/net.ipv4.tcp_congestion_control/d" /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null

# 写入干净配置
echo -e "net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr" | sudo tee /etc/sysctl.d/99-bbr.conf > /dev/null

# 立即生效
sudo sysctl -w net.core.default_qdisc=fq
sudo sysctl -w net.ipv4.tcp_congestion_control=bbr

echo -e "\n===== 最终验证 ====="
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc
echo "完成"
'