#!/bin/sh
set -eu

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

script_dir=$(dirname "$0")
local_script="$script_dir/ssl.bash"
if [ -f "$local_script" ]; then
  exec bash "$local_script" "$@"
fi

tmp_script=$(mktemp)
cleanup() {
  rm -f "$tmp_script"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

script_url="https://raw.githubusercontent.com/penggan00/ss/main/ssl.bash"
if command -v wget >/dev/null 2>&1; then
  wget -qO "$tmp_script" "$script_url"
elif command -v curl >/dev/null 2>&1; then
  curl -fsSL "$script_url" -o "$tmp_script"
else
  echo "需要 wget 或 curl 才能下载 ssl.bash。" >&2
  exit 1
fi

bash "$tmp_script" "$@"
