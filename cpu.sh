awk '{printf "CPU 温度: %.1f °C\n", $1/1000}' /sys/class/thermal/thermal_zone0/temp
for cpu in /sys/devices/system/cpu/cpu[0-9]*; do
  if [ -d $cpu/cpufreq ]; then
    echo "=== $cpu ==="
    echo "模式: $(cat $cpu/cpufreq/scaling_governor)"
    echo "当前: $(cat $cpu/cpufreq/scaling_cur_freq) Hz"
    echo "最大: $(cat $cpu/cpufreq/cpuinfo_max_freq) Hz"
    echo "最小: $(cat $cpu/cpufreq/cpuinfo_min_freq) Hz"
  fi
done
