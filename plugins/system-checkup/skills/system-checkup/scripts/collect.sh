#!/usr/bin/env bash
# Emits a measured system report. Every number here comes from a real command;
# a probe that fails prints [측정불가: reason] instead of a value.
set -uo pipefail
export LC_ALL=C

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ALL_MODULES="storage memory security residue health"

WIDTH=14
LABEL_W=16
DU_TIMEOUT=${DU_TIMEOUT:-300}
CMD_TIMEOUT=${CMD_TIMEOUT:-30}
WITH_DU=1
WITH_DOCKER=1
TARGET_DIR="$HOME"
MODULES=""

usage() {
  cat <<EOF
usage: collect.sh [module ...] [--quick] [--no-docker] [--dir=PATH] [--width=N]
  modules: $ALL_MODULES | full   (기본: storage memory)
EOF
}

for arg in "$@"; do
  case "$arg" in
    storage|memory|security|residue|health) MODULES="$MODULES $arg" ;;
    full) MODULES=$ALL_MODULES ;;
    --quick) WITH_DU=0 ;;
    --no-docker) WITH_DOCKER=0 ;;
    --dir=*) TARGET_DIR="${arg#*=}" ;;
    --width=*) WIDTH="${arg#*=}" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done
[ -z "$MODULES" ] && MODULES="storage memory"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/system-checkup.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

. "$HERE/lib.sh"

# 용량 측정이 디스크와 CPU 를 쓰므로, 점검이 만든 부하가 섞이기 전에 먼저 읽어 둔다.
LOAD_START=$(cat /proc/loadavg 2>/dev/null || sysctl -n vm.loadavg 2>/dev/null | tr -d '{}')
for r in cpu io memory; do
  awk -v r="$r" '$1 == "some" {sub(/^avg60=/, "", $3); printf "%s %d\n", r, $3}' "/proc/pressure/$r" 2>/dev/null
done >"$WORK/psi"

echo "SYSTEM CHECKUP  —  $(uname -n)  —  $(date '+%Y-%m-%d %H:%M:%S %Z')"
UP=$(uptime -p 2>/dev/null | sed 's/^up//')
[ -z "$UP" ] && UP=$(uptime 2>/dev/null | sed -E 's/^.* up +/ /; s/, +[0-9]+ users?.*//')
echo "kernel $(uname -r)  /  uptime${UP:- ?}  /  모듈: ${MODULES# }"
hr

for m in $ALL_MODULES; do
  case " $MODULES " in *" $m "*) . "$HERE/modules/$m.sh" ;; esac
done

echo "## 경고"
if [ ${#WARNINGS[@]} -eq 0 ]; then
  echo "  없음 — 측정된 모든 항목이 임계값 이내"
else
  for w in "${WARNINGS[@]}"; do echo "  ⚠ $w"; done
fi
echo
echo "(임계값 — 디스크 80/90%, 메모리 80/92%, 스왑 50/80%, load 코어당 1.0/2.0, 대기 시간 20%)"
