# health: 재부팅 필요 여부, 업데이트 대기, 오류 로그, 온도, 디스크·배터리 상태

echo "## 가동 · 업데이트"
if [ -r /proc/uptime ]; then
  up_days=$(awk '{printf "%d", $1/86400}' /proc/uptime)
else
  boot=$(sysctl -n kern.boottime 2>/dev/null | sed -E 's/^\{ sec = ([0-9]+).*/\1/')
  up_days=$(( ($(date +%s) - ${boot:-$(date +%s)}) / 86400 ))
fi
echo "  재부팅 없이 ${up_days}일째"

if [ -e /var/run/reboot-required ]; then
  pk=$(sort -u /var/run/reboot-required.pkgs 2>/dev/null | paste -sd' ' -)
  echo "  재부팅 필요: ${pk:-사유 미상}"
  warn "재부팅 필요 (${up_days}일째 가동) — 설치된 업데이트가 아직 적용되지 않음"
elif command -v needs-restarting >/dev/null 2>&1; then
  nr=$(timeout 60 needs-restarting -r 2>/dev/null); rc=$?
  if [ "$rc" -eq 1 ] && [ -n "$nr" ]; then
    pk=$(printf '%s\n' "$nr" | sed -n 's/^ *\* *//p' | awk '{print $1}' | sort -u | paste -sd' ' -)
    echo "  재부팅 필요: ${pk:-사유 미상}"
    warn "재부팅 필요 (${up_days}일째 가동) — 설치된 업데이트가 아직 적용되지 않음"
  elif [ "$rc" -ne 0 ]; then
    echo "  [측정불가: 재부팅 필요 여부 — needs-restarting 실패]"
  fi
elif rpm -q kernel-core >/dev/null 2>&1; then
  newest=$(rpm -q --last kernel-core | awk 'NR == 1 {sub(/^kernel-core-/, "", $1); print $1}')
  if [ "$newest" = "$(uname -r)" ]; then
    echo "  커널은 설치된 것 중 최신 — 라이브러리 때문에 재부팅이 필요한지는 [측정불가: needs-restarting 없음, yum-utils 패키지]"
  else
    echo "  재부팅 필요: 새 커널 $newest"
    warn "재부팅 필요 (${up_days}일째 가동) — 새 커널 $newest 이 아직 적용되지 않음"
  fi
elif [ "$IS_MAC" -eq 0 ] && [ ! -e /usr/share/update-notifier/notify-reboot-required ] && [ ! -e /etc/kernel/postinst.d/unattended-upgrades ]; then
  echo "  [측정불가: 재부팅 필요 여부 — 이 배포판은 /var/run/reboot-required 를 만들지 않음]"
fi

if command -v apt >/dev/null 2>&1; then
  UPG=$(apt list --upgradable 2>/dev/null | tail -n +2)
  n_upg=$(printf '%s' "$UPG" | grep -c .)
  n_sec=$(printf '%s' "$UPG" | grep -c -- '-security')
  echo "  업데이트 대기 ${n_upg}개 (보안 ${n_sec}개) — 목록 갱신 $(ago "$(days_since /var/lib/apt/lists)") 기준"
  [ "$n_sec" -gt 0 ] && warn "보안 업데이트 ${n_sec}개 대기"
elif command -v dnf >/dev/null 2>&1; then
  # -C 는 이미 받아 둔 목록만 쓴다. 없으면 수십 MB 를 새로 받지 않고 못 쟀다고 말한다.
  if UPG=$(timeout 60 dnf -q -C repoquery --upgrades --qf '%{name}' 2>/dev/null) &&
     SEC=$(timeout 60 dnf -q -C updateinfo list --updates --security 2>/dev/null); then
    n_upg=$(printf '%s\n' "$UPG" | sort -u | grep -c .)
    n_sec=$(printf '%s\n' "$SEC" | awk 'NF >= 3 {print $3}' | sed -E 's/-[^-]+-[^-]+$//' | sort -u | grep -c .)
    echo "  업데이트 대기 ${n_upg}개 (보안 ${n_sec}개) — 목록 갱신 $(ago "$(days_since /var/cache/dnf)") 기준"
    [ "$n_sec" -gt 0 ] && warn "보안 업데이트 ${n_sec}개 대기"
  else
    echo "  [측정불가: 시스템 업데이트 — 받아 둔 dnf 목록 없음. sudo dnf makecache 뒤에 다시]"
  fi
elif [ "$IS_MAC" -eq 0 ]; then
  echo "  [측정불가: 시스템 업데이트 — apt·dnf 없음, 배포판의 패키지 관리자로 확인]"
fi
if [ "$IS_MAC" -eq 1 ]; then
  if [ "$WITH_DU" -eq 1 ]; then
    SWU=$(timeout 60 softwareupdate -l 2>&1)
    n_swu=$(printf '%s\n' "$SWU" | grep -c '^\* Label')
    if printf '%s\n' "$SWU" | grep -q 'No new software available'; then
      echo "  macOS 업데이트 없음"
    elif [ "$n_swu" -gt 0 ]; then
      echo "  macOS 업데이트 ${n_swu}개"
      printf '%s\n' "$SWU" | sed -n 's/^\* Label: /    /p'
      warn "macOS 업데이트 ${n_swu}개 대기"
    else
      echo "  [측정불가: softwareupdate 가 60초 안에 답하지 않음]"
    fi
  else
    echo "  macOS 업데이트 [측정 안 함: --quick]"
  fi
fi
if command -v brew >/dev/null 2>&1; then
  echo "  brew 업데이트 대기 $(HOMEBREW_NO_AUTO_UPDATE=1 timeout 60 brew outdated -q 2>/dev/null | grep -c .)개 — 마지막 brew update 기준"
fi
hr

echo "## 오류 로그"
if [ "$JOURNAL_OK" -eq 1 ]; then
  echo "  최근 7일 오류를 많이 낸 서비스 (건수)"
  ERRS=$(timeout "$CMD_TIMEOUT" journalctl -p 3 --since=-7d --no-pager -q -o short 2>/dev/null | awk '{s=$5; sub(/\[[0-9]+\]:?$/, "", s); sub(/:$/, "", s); print s}' | sort | uniq -c | sort -rn | head -6)
  [ -n "$ERRS" ] && printf '%s\n' "$ERRS" | sed 's/^/  /' || echo "    없음"
  n_io=$(timeout "$CMD_TIMEOUT" journalctl -k -b --no-pager -q 2>/dev/null | grep -ciE 'I/O error|EXT4-fs error|XFS .*(error|corrupt|shut)|nvme.*(timeout|reset)|ata[0-9]+.*(error|failed)')
  echo "  이번 부팅 중 디스크 I/O 오류 ${n_io}건"
  [ "$n_io" -gt 0 ] && warn "커널 로그에 디스크 I/O 오류 ${n_io}건 — 디스크 상태 확인 필요"
elif [ "$IS_MAC" -eq 0 ]; then
  echo "  $JOURNAL_NA"
else
  echo "  [측정 안 함: macOS 통합 로그는 조회가 느려 건너뜀 — 필요하면 log show --last 1h --predicate 'messageType == fault']"
fi
hr

echo "## 온도 · 하드웨어"
if command -v sensors >/dev/null 2>&1; then
  SENS=$(sensors 2>/dev/null | grep -E '^(Package id|Composite)')
  [ -n "$SENS" ] && printf '%s\n' "$SENS" | sed 's/^/    /'
  hot=$(printf '%s\n' "$SENS" | awk '{t=""; h=""
    for (i = 1; i <= NF; i++) { if (t == "" && $i ~ /^\+[0-9]/) t=$i+0; if ($i == "(high" || $i == "high") h=$(i+2)+0 }
    if (t != "" && h > 0 && t >= h - 5) printf "%s(%d도, 경고선 %d도) ", $1, t, h}')
  [ -n "$hot" ] && warn "온도가 경고선에 근접: $hot"
elif [ "$IS_MAC" -eq 1 ]; then
  lim=$(pmset -g therm 2>/dev/null | awk -F'= *' '/CPU_Speed_Limit/ {print $2+0}')
  if [ -n "$lim" ]; then
    echo "    CPU 속도 제한 ${lim}% (100 이면 열로 인한 제한 없음)"
    [ "$lim" -lt 100 ] && warn "열 때문에 CPU 속도가 ${lim}%로 제한되고 있음"
  else
    echo "    열 제한 기록 없음 (pmset -g therm)"
  fi
else
  echo "    [측정불가: sensors 없음 — lm-sensors 미설치]"
fi

if [ "$IS_MAC" -eq 1 ]; then
  smart=$(diskutil info / 2>/dev/null | awk -F': *' '/SMART Status/ {print $2}')
  echo "    디스크 SMART: ${smart:-[측정불가]}"
  case "$smart" in ""|Verified|"Not Supported") ;; *) warn "디스크 SMART 상태가 Verified 가 아님: $smart" ;; esac
  BATT=$(timeout "$CMD_TIMEOUT" system_profiler SPPowerDataType 2>/dev/null | grep -E 'Cycle Count|Condition|Maximum Capacity' | sed 's/^ *//' | paste -sd',' - | sed 's/,/, /g')
  [ -n "$BATT" ] && echo "    배터리: $BATT"
else
  if grep -qE '\[U*_[U_]*\]' /proc/mdstat 2>/dev/null; then
    echo "    소프트웨어 RAID: 빠진 디스크 있음 (/proc/mdstat)"
    warn "소프트웨어 RAID 에서 디스크가 빠져 있음 — 하나 더 고장 나면 데이터를 잃을 수 있음"
  fi
  echo "    디스크 수명은 sudo 가 필요: sudo smartctl -H <장치> 또는 sudo nvme smart-log <장치>"
fi
hr
