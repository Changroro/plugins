# residue: 실패한 서비스, 안 쓰는 패키지, 죽은 자동 시작, 깨진 링크, 이미 끝났는데 남은 것

echo "## 실패한 서비스 · 자동 시작"
if command -v systemctl >/dev/null 2>&1; then
  for scope in "" "--user"; do
    failed=$(systemctl $scope --failed --no-legend --plain 2>/dev/null | awk '{print $1}')
    [ -z "$failed" ] && continue
    if [ -z "$scope" ]; then label="시스템"; else label="사용자"; fi
    echo "  실패한 $label 서비스"
    printf '%s\n' "$failed" | sed 's/^/    /'
    warn "실패한 $label 서비스 $(printf '%s\n' "$failed" | count)개"
  done

  dead_units=""
  for f in "$HOME"/.config/systemd/user/*.service; do
    [ -f "$f" ] || continue
    wd=$(sed -n 's/^WorkingDirectory=[-~]*//p' "$f" | head -1 | sed "s|^%h|$HOME|")
    exe=$(sed -n 's/^ExecStart=[-@+!:]*//p' "$f" | head -1 | awk '{print $1}')
    case "$wd" in /*) [ -d "$wd" ] || dead_units="$dead_units    ${f##*/} — 작업 폴더 없음: $wd"$'\n' ;; esac
    case "$exe" in /*) [ -e "$exe" ] || dead_units="$dead_units    ${f##*/} — 실행 파일 없음: $exe"$'\n' ;; esac
  done
  if [ -n "$dead_units" ]; then
    echo "  대상이 사라진 사용자 서비스 파일"
    printf '%s' "$dead_units"
  fi

  dead_auto=""
  for f in "$HOME"/.config/autostart/*.desktop; do
    [ -f "$f" ] || continue
    exe=$(sed -n 's/^Exec=//p' "$f" | head -1 | sed -E 's/^env +//; s/^([A-Za-z_]+=[^ ]* +)*//' | awk '{print $1}' | tr -d '"')
    [ -z "$exe" ] && continue
    command -v "$exe" >/dev/null 2>&1 || [ -e "$exe" ] || dead_auto="$dead_auto    ${f##*/} — 실행 파일 없음: $exe"$'\n'
  done
  dup_auto=$(sed -n 's/^Exec=//p' "$HOME"/.config/autostart/*.desktop 2>/dev/null | sort | uniq -d)
  if [ -n "$dead_auto$dup_auto" ]; then
    echo "  로그인 자동 시작 문제"
    printf '%s' "$dead_auto"
    [ -n "$dup_auto" ] && printf '%s\n' "$dup_auto" | sed 's/^/    중복 등록: /'
  fi
fi
if [ "$IS_MAC" -eq 1 ]; then
  lfail=$(launchctl list 2>/dev/null | awk 'NR > 1 && $2 != "0" && $2 != "-" && $3 !~ /^com\.apple\./ {print $3 " (종료코드 " $2 ")"}')
  if [ -n "$lfail" ]; then
    echo "  비정상 종료한 launchd 작업 (Apple 것 제외)"
    printf '%s\n' "$lfail" | head -15 | sed 's/^/    /'
  fi
  dead_la=""
  for f in "$HOME"/Library/LaunchAgents/*.plist; do
    [ -f "$f" ] || continue
    prog=$(plutil -extract Program raw "$f" 2>/dev/null || plutil -extract ProgramArguments.0 raw "$f" 2>/dev/null)
    case "$prog" in /*) [ -e "$prog" ] || dead_la="$dead_la    ${f##*/} — 실행 파일 없음: $prog"$'\n' ;; esac
  done
  if [ -n "$dead_la" ]; then
    echo "  대상이 사라진 LaunchAgent"
    printf '%s' "$dead_la"
    warn "실행 파일이 없는 LaunchAgent $(printf '%s' "$dead_la" | count)개"
  fi
fi
hr

echo "## 패키지"
if command -v dpkg >/dev/null 2>&1; then
  echo "  안 쓰는 의존 패키지(autoremove 대상)  $(apt-get -s autoremove 2>/dev/null | grep -c '^Remv')개"
  echo "  지웠는데 설정만 남은 패키지(rc)       $(dpkg -l 2>/dev/null | grep -c '^rc')개"
  echo "  설치된 커널                           $(dpkg -l 'linux-image-[0-9]*' 2>/dev/null | grep -c '^ii')개 (현재 $(uname -r))"
  held=$(apt-mark showhold 2>/dev/null | paste -sd' ' -)
  [ -n "$held" ] && echo "  업데이트 고정(hold)                   $held"
  n_srcjunk=$(ls /etc/apt/sources.list.d/ 2>/dev/null | grep -cE '\.(distUpgrade|save|bak|dpkg-old)$')
  [ "$n_srcjunk" -gt 0 ] && echo "  apt 저장소 목록의 옛 사본             ${n_srcjunk}개 (/etc/apt/sources.list.d)"
fi
if command -v dnf >/dev/null 2>&1; then
  if unneeded=$(timeout 60 dnf -q -C repoquery --unneeded 2>/dev/null); then
    echo "  안 쓰는 의존 패키지(autoremove 대상)  $(printf '%s\n' "$unneeded" | grep -c .)개"
  else
    echo "  안 쓰는 의존 패키지                   [측정불가: 받아 둔 dnf 목록 없음]"
  fi
  echo "  설치된 커널                           $(rpm -q kernel-core 2>/dev/null | grep -c '^kernel-core-')개 (현재 $(uname -r))"
  n_rpmconf=$(timeout 30 find /etc -xdev \( -name '*.rpmnew' -o -name '*.rpmsave' \) 2>/dev/null | count)
  [ "$n_rpmconf" -gt 0 ] && echo "  업데이트가 남긴 설정 사본             ${n_rpmconf}개 (/etc 의 .rpmnew·.rpmsave — 새 설정이 반영되지 않았을 수 있음)"
fi
if command -v snap >/dev/null 2>&1; then
  echo "  비활성 snap 옛 버전                   $(snap list --all 2>/dev/null | grep -c disabled)개"
fi
if [ "$IS_MAC" -eq 0 ] && ! command -v dpkg >/dev/null 2>&1 && ! command -v dnf >/dev/null 2>&1; then
  echo "  [측정불가: 시스템 패키지 — dpkg·dnf 없음, 배포판의 패키지 관리자로 확인]"
elif [ "$IS_MAC" -eq 1 ] && ! command -v brew >/dev/null 2>&1; then
  echo "  [측정불가: brew 없음]"
fi
if command -v brew >/dev/null 2>&1; then
  export HOMEBREW_NO_AUTO_UPDATE=1
  echo "  brew 안 쓰는 의존 패키지              $(timeout 60 brew autoremove --dry-run 2>/dev/null | tail -n +2 | grep -c .)개"
  bc_line=$(timeout 60 brew cleanup -n 2>/dev/null | grep -i 'would free' | sed 's/^==> //')
  [ -n "$bc_line" ] && echo "  brew cleanup                          $bc_line"
fi
hr

echo "## 깨진 심볼릭 링크"
# Singleton*(앱 잠금), *.wants/(systemd 는 링크 이름만 본다), debug/latest 는 깨져 보여도 정상이다.
LINK_DIRS=("$HOME/.local/bin" "$HOME/bin" "$HOME/.config" "$HOME/.claude/skills" "$HOME/.agents/skills" "$HOME/.codex/skills" /usr/local/bin)
[ "$IS_MAC" -eq 1 ] && LINK_DIRS+=("$HOME/Library/LaunchAgents" /opt/homebrew/bin)
BROKEN_LINKS=$(for d in "${LINK_DIRS[@]}"; do
  [ -d "$d" ] || continue
  timeout 60 find "$d" -maxdepth 3 -type l ! -name 'Singleton*' ! -path '*.wants/*' 2>/dev/null | while IFS= read -r l; do
    [ -e "$l" ] || echo "$l"
  done
done)
if [ -z "$BROKEN_LINKS" ]; then
  echo "  없음"
else
  echo "  $(printf '%s\n' "$BROKEN_LINKS" | count)개 (폴더별)"
  printf '%s\n' "$BROKEN_LINKS" | sed 's|/[^/]*$||' | sort | uniq -c | sort -rn | head -8 | sed 's/^/  /'
fi
hr

echo "## 끝났는데 남아 있는 것"
ZOMB=$(ps -Ao stat=,ppid= 2>/dev/null | awk '$1 ~ /^Z/ {print $2}')
if [ -n "$ZOMB" ]; then
  echo "  좀비 프로세스 $(printf '%s\n' "$ZOMB" | count)개 (부모별 — 부모를 재시작해야 사라진다)"
  printf '%s\n' "$ZOMB" | sort | uniq -c | sort -rn | head -4 | while read -r c p; do
    printf '    %4s개  %s (pid %s)\n' "$c" "$(ps -o comm= -p "$p" 2>/dev/null | sed 's|.*/||')" "$p"
  done
else
  echo "  좀비 프로세스 없음"
fi

held_files

if [ "$WITH_DOCKER" -eq 1 ] && command -v docker >/dev/null 2>&1; then
  n_exit=$(timeout "$CMD_TIMEOUT" docker ps -aq --filter status=exited --filter status=dead --filter status=created 2>/dev/null | count)
  n_dvol=$(timeout "$CMD_TIMEOUT" docker volume ls -qf dangling=true 2>/dev/null | count)
  echo "  종료된 Docker 컨테이너 ${n_exit}개 · 컨테이너가 안 쓰는 볼륨 ${n_dvol}개"
fi

if [ "$IS_MAC" -eq 1 ]; then
  CRASH_DIR="$HOME/Library/Logs/DiagnosticReports"
else
  CRASH_DIR=/var/crash
fi
n_crash=$(ls "$CRASH_DIR" 2>/dev/null | grep -cE '\.(crash|ips|diag|hang)$')
n_kdump=$(find /var/crash -mindepth 1 -maxdepth 1 -type d 2>/dev/null | count)
if [ "$IS_MAC" -eq 0 ] && [ "$n_kdump" -gt 0 ]; then
  echo "  커널이 죽을 때 남긴 기록 ${n_kdump}개 (/var/crash)"
  warn "커널 충돌 기록 ${n_kdump}개 — 서버가 갑자기 재부팅된 적이 있다는 뜻"
fi
[ "$n_crash" -gt 0 ] && echo "  충돌 보고서 ${n_crash}개, $(size_of "$CRASH_DIR") ($CRASH_DIR)"
hr
