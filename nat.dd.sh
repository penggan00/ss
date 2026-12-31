#!/usr/bin/env bash
set -euo pipefail

SCRIPT_URL="https://raw.githubusercontent.com/penggan00/ss/main/nat.sh"
SCRIPT_CONTENT=$(curl -fsSL "$SCRIPT_URL") || {
  echo "错误：无法下载 nat.sh。" >&2
  exit 1
}

exec bash -c "$SCRIPT_CONTENT" -- del
