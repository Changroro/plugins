# security: 방화벽, 외부로 열린 포트, Docker 공개 포트, SSH, 원격 접속 도구, 계정

echo "## 방화벽"
FW_ON=0
if [ "$IS_MAC" -eq 1 ]; then
  SFW=/usr/libexec/ApplicationFirewall/socketfilterfw
  fw=$("$SFW" --getglobalstate 2>/dev/null)
  if [ -z "$fw" ]; then
    echo "  [측정불가: socketfilterfw 실패]"
  else
    echo "  $fw"
    echo "  $("$SFW" --getstealthmode 2>/dev/null)"
    case "$fw" in *enabled*|*"State = 1"*|*"State = 2"*) FW_ON=1 ;; *) warn "macOS 방화벽이 꺼져 있음" ;; esac
  fi
elif command -v ufw >/dev/null 2>&1; then
  st_ufw=$(systemctl is-active ufw 2>/dev/null)
  en_ufw=$(grep -h '^ENABLED=' /etc/ufw/ufw.conf 2>/dev/null)
  echo "  ufw: 서비스 ${st_ufw:-?} / ${en_ufw:-ENABLED=?}"
  echo "  규칙은 sudo 가 필요: sudo ufw status verbose"
  if [ "$st_ufw" = active ] && [ "$en_ufw" = "ENABLED=yes" ]; then FW_ON=1; else warn "ufw 가 꺼져 있음"; fi
elif [ "$(systemctl is-active firewalld 2>/dev/null)" = active ]; then
  echo "  firewalld: active (규칙: sudo firewall-cmd --list-all)"
  FW_ON=1
elif command -v firewall-cmd >/dev/null 2>&1; then
  echo "  firewalld: 꺼짐"
  warn "firewalld 가 꺼져 있음"
else
  echo "  [측정불가: ufw·firewalld 없음 — nftables/iptables 규칙은 sudo nft list ruleset 으로 확인]"
fi
if command -v getenforce >/dev/null 2>&1; then
  se=$(getenforce 2>/dev/null)
  echo "  SELinux: ${se:-[측정불가]}"
  case "$se" in Permissive|Disabled) warn "SELinux 가 막지 않는 상태임: $se" ;; esac
fi
hr

echo "## 외부에서 접근 가능한 포트 (127.0.0.1 전용 제외)"
if command -v ss >/dev/null 2>&1; then
  LISTEN=$(ss -tlnpH 2>/dev/null | awk '{
    a=$4; n=split(a, s, ":"); port=s[n]; addr=substr(a, 1, length(a)-length(port)-1)
    if (addr ~ /^127\./ || addr == "[::1]") next
    proc="(다른 사용자·컨테이너)"; if (match($0, /users:\(\("[^"]+"/)) proc=substr($0, RSTART+9, RLENGTH-10)
    gsub(/[][]/, "", addr); if (addr == "0.0.0.0" || addr == "::" || addr == "*") addr="모든 네트워크"
    print port "\t" addr "\t" proc }' | sort -u | sort -t$'\t' -s -k1,1n)
else
  # lsof 는 sudo 없이 시스템 프로세스(sshd, 화면 공유)를 못 본다. netstat 으로 빠진 포트를 채운다.
  LISTEN=$({ lsof +c 0 -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {
    a=$9; n=split(a, s, ":"); port=s[n]; addr=substr(a, 1, length(a)-length(port)-1)
    if (addr ~ /^127\./ || addr == "[::1]") next
    gsub(/[][]/, "", addr); if (addr == "*") addr="모든 네트워크"
    print port "\t" addr "\t" $1 }'
    netstat -an -p tcp 2>/dev/null | awk '$NF == "LISTEN" {
      a=$4; n=split(a, s, "."); port=s[n]; addr=substr(a, 1, length(a)-length(port)-1)
      if (addr ~ /^127\./ || addr == "::1" || addr ~ /%lo0$/) next
      if (addr == "*") addr="모든 네트워크"
      print port "\t" addr "\t?" }'; } | awk -F'\t' '$3 != "?" {seen[$1]=1; print; next} {rest[++n]=$0; p[n]=$1}
        END {for (i=1; i<=n; i++) if (!(p[i] in seen)) {sub(/\?$/, "(다른 사용자·시스템)", rest[i]); print rest[i]}}' | sort -u | sort -t$'\t' -s -k1,1n)
fi
if [ -z "$LISTEN" ]; then
  echo "  없음"
else
  n_listen=$(printf '%s\n' "$LISTEN" | count)
  echo "  $(printf '%s\n' "$LISTEN" | cut -f1 | uniq | count)개 포트"
  printf '%s\n' "$LISTEN" | head -40 | while IFS=$'\t' read -r port addr proc; do
    printf '    %-7s %s %s\n' "$port" "$(pad "$addr" 26)" "$proc"
  done
  [ "$n_listen" -gt 40 ] && echo "    … $((n_listen - 40))개 더"
fi

if [ "$WITH_DOCKER" -eq 1 ] && command -v docker >/dev/null 2>&1; then
  DPUB=$(timeout "$CMD_TIMEOUT" docker ps --format '{{.Label "com.docker.compose.project"}}|{{.Names}}|{{.Ports}}' 2>/dev/null | awk -F'|' '{
    n=split($3, p, ", "); out=""
    for (i = 1; i <= n; i++) if (p[i] ~ /^0\.0\.0\.0:/) { x=p[i]; sub(/^0\.0\.0\.0:/, "", x); sub(/->.*/, "", x); out=out x " " }
    if (out != "") printf "%s\t%s\t%s\n", ($1 == "" ? "-" : $1), $2, out }' | sort)
  if [ -n "$DPUB" ]; then
    n_dpub=$(printf '%s\n' "$DPUB" | count)
    echo
    echo "  Docker 가 모든 네트워크에 공개한 포트 (묶음 / 컨테이너 / 포트)"
    printf '%s\n' "$DPUB" | while IFS=$'\t' read -r proj name ports; do
      printf '    %-18s %-30s %s\n' "$proj" "$name" "$ports"
    done
    # Docker 는 iptables 규칙을 직접 넣어서 ufw 의 기본 차단보다 먼저 통과시킨다.
    warn "Docker 컨테이너 ${n_dpub}개가 포트를 모든 네트워크에 공개 — 호스트 방화벽 규칙과 무관하게 열릴 수 있다 (포트를 127.0.0.1:로 묶으면 닫힌다)"
  fi
fi
hr

echo "## SSH"
SSH_CONF=$(sshd_lines /etc/ssh/sshd_config)
SSH_PORTS=$(printf '%s\n' "$SSH_CONF" | awk '$1 == "port" && !s[$2]++ {print $2}')
SSH_ON=$(for p in ${SSH_PORTS:-22}; do printf '%s\n' "$LISTEN" | grep -q "^$p	" && echo "$p"; done | paste -sd' ' -)
if [ -n "$SSH_ON" ]; then
  echo "  SSH 서버 켜짐 (포트 $SSH_ON)"
  pw=$(sshd_value passwordauthentication yes)
  root=$(sshd_value permitrootlogin prohibit-password)
  kbd=$(sshd_value kbdinteractiveauthentication yes)
  pam=$(sshd_value usepam no)
  if [ "$pw$root$kbd$pam" != "${pw#\?}${root#\?}${kbd#\?}${pam#\?}" ]; then
    echo "    [측정불가: 일부 설정(아래 ?) — 설정 파일을 읽을 권한 없음. sudo sshd -T | grep -iE 'passwordauth|permitroot|kbdinter' 로 확인]"
  fi
  echo "    비밀번호 로그인 $pw / 키보드 대화형 인증 $kbd / root 로그인 $root (Match 조건은 제외)"
  if [ "$pw" = yes ]; then
    warn "SSH 비밀번호 로그인이 허용됨"
  elif [ "$pw" = no ] && [ "$kbd" = yes ] && [ "$pam" = yes ]; then
    warn "SSH 비밀번호 로그인은 껐지만 키보드 대화형 인증이 켜져 있어 비밀번호로 들어올 수 있음 (KbdInteractiveAuthentication no 로 닫는다)"
  fi
  [ "$root" = yes ] && warn "SSH root 로그인 허용 (PermitRootLogin yes)"
  if [ "$IS_MAC" -eq 0 ] && [ "$JOURNAL_OK" -eq 0 ]; then
    echo "  로그인 기록 $JOURNAL_NA"
  elif [ "$JOURNAL_OK" -eq 1 ]; then
    SSHLOG=$(timeout "$CMD_TIMEOUT" journalctl -u ssh -u sshd --since=-7d --no-pager -q 2>/dev/null)
    echo "  최근 7일 로그인 성공 (횟수 방식 IP)"
    printf '%s\n' "$SSHLOG" | awk '/Accepted (password|publickey)/ {for (i = 1; i <= NF; i++) if ($i == "Accepted") print $(i+1), $(i+5)}' | sort | uniq -c | sort -rn | head -6 | sed 's/^/  /'
    n_fail=$(printf '%s\n' "$SSHLOG" | grep -cE 'Failed password|Invalid user')
    echo "  최근 7일 로그인 실패 ${n_fail}건"
    [ "$n_fail" -ge 50 ] && warn "SSH 로그인 실패 ${n_fail}건 (7일) — 외부에서 대입 시도 중일 수 있음"
  fi
elif [ -z "$SSH_PORTS" ] && printf '%s\n' "$SSH_CONF" | grep -q '^?'; then
  echo "  [측정불가: 22번에서는 듣지 않지만, 설정을 읽을 권한이 없어 다른 포트를 쓰는지 모름]"
else
  echo "  SSH 서버 꺼짐 (포트 ${SSH_PORTS:-22} 에서 듣지 않음)"
fi
if [ -f "$HOME/.ssh/authorized_keys" ]; then
  echo "  이 계정에 들어올 수 있는 키 $(grep -cvE '^[[:space:]]*(#|$)' "$HOME/.ssh/authorized_keys")개 (~/.ssh/authorized_keys)"
fi
hr

echo "## 원격 접속 도구 · 계정"
TS=$(command -v tailscale || echo /Applications/Tailscale.app/Contents/MacOS/Tailscale)
if [ -x "$TS" ]; then
  ts=$(timeout "$CMD_TIMEOUT" "$TS" status --peers=false 2>/dev/null | head -1)
  echo "  tailscale: ${ts:-꺼짐 또는 로그아웃}"
  n_serve=$(timeout "$CMD_TIMEOUT" "$TS" serve status 2>/dev/null | grep -c 'proxy\|-->')
  [ "$n_serve" -gt 0 ] && echo "    serve 로 내 기기들에 공개한 것 ${n_serve}개"
  if timeout "$CMD_TIMEOUT" "$TS" funnel status 2>/dev/null | grep -q 'Funnel on'; then
    warn "tailscale funnel 이 켜져 있음 — 인터넷 전체에 공개되는 서비스가 있다 (tailscale funnel status)"
  fi
fi
for t in rustdesk anydesk teamviewerd chrome-remote-desktop xrdp x11vnc sunshine; do
  pgrep -if "$t" >/dev/null 2>&1 && echo "  $t: 실행 중"
done
if [ "$IS_MAC" -eq 1 ]; then
  printf '%s\n' "$LISTEN" | grep -q '^5900	' && echo "  화면 공유(VNC 5900): 켜짐"
  printf '%s\n' "$LISTEN" | grep -q '^3283	' && echo "  원격 관리(ARD 3283): 켜짐"
  echo "  로그인 가능한 계정: $(dscl . list /Users UniqueID 2>/dev/null | awk '$2 >= 500 {printf "%s ", $1}')"
else
  echo "  로그인 가능한 계정: $(awk -F: '$7 !~ /(nologin|false|sync)$/ {printf "%s ", $1}' /etc/passwd)"
  echo "  sudo 가능: $(getent group sudo wheel 2>/dev/null | cut -d: -f4 | paste -sd, -)"
fi
hr
