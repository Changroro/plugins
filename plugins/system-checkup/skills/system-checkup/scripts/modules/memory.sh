# memory: 메모리·스왑, CPU, 프로세스, GPU, 브라우저

echo "## 메모리 · 스왑"
mt=0 ma=0 st=0 sf=0 bc=0 spct=0
if [ -r /proc/meminfo ]; then
  mt=$(awk '/^MemTotal:/{print $2*1024}' /proc/meminfo)
  ma=$(awk '/^MemAvailable:/{print $2*1024}' /proc/meminfo)
  st=$(awk '/^SwapTotal:/{print $2*1024}' /proc/meminfo)
  sf=$(awk '/^SwapFree:/{print $2*1024}' /proc/meminfo)
  bc=$(awk '/^Cached:/{c=$2} /^Buffers:/{b=$2} END{print (c+b)*1024}' /proc/meminfo)
elif command -v vm_stat >/dev/null 2>&1; then
  mt=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
  # free+inactive+speculative is the closest macOS analogue of MemAvailable.
  read -r ma bc <<<"$(vm_stat 2>/dev/null | awk '
    /page size of/ {ps=$8+0}
    /^Pages free:/ {f=$3+0} /^Pages inactive:/ {i=$3+0} /^Pages speculative:/ {s=$3+0} /^File-backed pages:/ {c=$3+0}
    END {printf "%.0f %.0f\n", (f+i+s)*ps, c*ps}')"
  read -r st su <<<"$(sysctl -n vm.swapusage 2>/dev/null | awk '
    function b(v,  u) {u=substr(v, length(v)); return (v+0) * (u=="K" ? 1024 : u=="M" ? 1048576 : u=="G" ? 1073741824 : 1)}
    {printf "%.0f %.0f\n", b($3), b($6)}')"
  ma=${ma:-0} bc=${bc:-0} st=${st:-0} su=${su:-0}
  sf=$((st - su))
fi
if [ "$mt" -gt 0 ]; then
  mu=$((mt - ma))
  mpct=$((mu * 100 / mt))
  row "메모리" "(사용 $(human "$mu")/$(human "$mt"), 여유 $(human "$ma"), 캐시 $(human "$bc"))" "$mpct" "$(level "$mpct" 80 92)"
  [ "$mpct" -ge 80 ] && warn "메모리 사용률 ${mpct}% — 여유 $(human "$ma")"

  if [ "$st" -gt 0 ]; then
    su=$((st - sf))
    spct=$((su * 100 / st))
    row "스왑" "(사용 $(human "$su")/$(human "$st"), 여유 $(human "$sf"))" "$spct" "$(level "$spct" 50 80)"
    if [ "$spct" -ge 80 ]; then
      warn "스왑 ${spct}% 소진 (여유 $(human "$sf")) — 메모리 압박이 이미 디스크로 넘어갔고, 더 밀리면 OOM 킬 대상이 됨"
    elif [ "$spct" -ge 50 ]; then
      warn "스왑 ${spct}% 사용 — 메모리 압박 신호"
    fi
    if command -v swapon >/dev/null 2>&1; then
      echo
      swapon --show=NAME,TYPE,SIZE,USED,PRIO 2>/dev/null | sed 's/^/    /'
    fi
  elif [ "$IS_MAC" -eq 1 ]; then
    echo "  스왑 없음 (macOS 는 필요할 때만 스왑 파일을 만듦 — 현재 압박 없음)"
  else
    echo "  스왑 없음"
    warn "스왑 미설정 — 메모리 초과 시 곧바로 OOM 킬"
  fi
else
  echo "  [측정불가: /proc/meminfo 와 vm_stat 모두 실패]"
fi

if [ "$spct" -ge 50 ] && [ -r /proc/self/status ]; then
  echo
  echo "  스왑 점유 상위"
  for f in /proc/[0-9]*/status; do
    awk '/^Name:/{n=$2} /^Pid:/{p=$2} /^VmSwap:/{if ($2 > 102400) printf "%d\t%s\t%s\n", $2, p, n}' "$f" 2>/dev/null
  done | sort -rn | head -5 | while IFS=$'\t' read -r kb pid name; do
    printf '    %9s  %-8s %s\n' "$(human $((kb * 1024)))" "$pid" "$name"
  done
fi

if [ "$IS_MAC" -eq 0 ] && [ "$JOURNAL_OK" -eq 0 ]; then
  echo "  메모리 부족 강제 종료 이력 $JOURNAL_NA"
elif [ "$JOURNAL_OK" -eq 1 ]; then
  OOM=$(timeout "$CMD_TIMEOUT" journalctl -k -b --no-pager -q 2>/dev/null | grep 'Out of memory: Killed process')
  if [ -n "$OOM" ]; then
    n_oom=$(printf '%s\n' "$OOM" | count)
    echo
    echo "  메모리 부족 강제 종료 — 이번 부팅 중 ${n_oom}건, 최근:"
    printf '%s\n' "$OOM" | tail -3 | sed -E 's/^([A-Za-z]+ +[0-9]+ [0-9:]+).*Killed process [0-9]+ \(([^)]*)\).*/    \1  \2/'
    n_oom7=$(timeout "$CMD_TIMEOUT" journalctl -k --since=-7d --no-pager -q 2>/dev/null | grep -c 'Out of memory: Killed process')
    [ "$n_oom7" -gt 0 ] && warn "최근 7일 동안 메모리 부족으로 ${n_oom7}개 프로세스가 강제 종료됨"
  fi
fi
hr

echo "## CPU"
CORES=$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 0)
read -r l1 l5 l15 _ <<<"$LOAD_START"
if [ -n "${l1:-}" ] && [ "$CORES" -gt 0 ]; then
  ratio=$(awk -v l="$l1" -v c="$CORES" 'BEGIN{printf "%d", l*100/c}')
  per=$(awk -v l="$l1" -v c="$CORES" 'BEGIN{printf "%.2f", l/c}')
  row "load" "(1m $l1 / 5m $l5 / 15m $l15 — ${CORES}코어, 코어당 $per)" "$ratio" "$(level "$ratio" 100 200)"
  [ "$ratio" -ge 100 ] && warn "load ${l1} 이 코어 수 ${CORES}를 넘음 — CPU 가 밀렸거나 디스크를 기다리는 작업이 많음"
  model=$(awk -F: '/^model name/{gsub(/^ /,"",$2); print $2; exit}' /proc/cpuinfo 2>/dev/null)
  [ -z "$model" ] && model=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
  [ -n "$model" ] && echo "    $model"
else
  echo "  [측정불가: loadavg 또는 코어 수 조회 실패]"
fi
# 최근 1분 중 작업이 그 자원을 기다리느라 멈춘 시간의 비율. load 만으로는 CPU 와 디스크를 못 가른다.
if [ -s "$WORK/psi" ]; then
  echo "    대기 시간(최근 1분): $(awk '{n=($1 == "cpu" ? "CPU" : $1 == "io" ? "디스크" : "메모리"); printf "%s%s %d%%", (NR > 1 ? " · " : ""), n, $2}' "$WORK/psi")"
  while read -r r pct; do
    [ "$pct" -ge 20 ] || continue
    case "$r" in cpu) r="CPU" ;; io) r="디스크" ;; memory) r="메모리" ;; esac
    warn "최근 1분 중 ${pct}% 동안 작업이 ${r} 를 기다림 — 느려진 원인일 수 있음"
  done <"$WORK/psi"
fi

echo
echo "  메모리 상위 프로세스"
ps -eo rss,pid,user,comm 2>/dev/null | tail -n +2 | sort -rn | head -6 | \
  while read -r rss pid user comm; do
    printf '    %9s  %-8s %-10s %s\n' "$(human $((rss * 1024)))" "$pid" "$user" "${comm##*/}"
  done
# 프로세스 하나하나는 작아도 같은 프로그램이 수십 개 떠서 합계가 큰 경우(브라우저, 에이전트)를 잡는다.
echo "  프로그램별 메모리 합계 (1GB 이상 — RSS 합이라 공유 메모리는 중복으로 잡힌다)"
ps -eo rss=,comm= 2>/dev/null | awk '$1 > 0 {r=$1; $1=""; sub(/^ +/,""); n=$0; sub(/.*\//,"",n); s[n]+=r; c[n]++}
  END {for (k in s) if (s[k] >= 1048576) printf "%.0f\t%d\t%s\n", s[k]*1024, c[k], k}' | sort -rn | head -8 | \
  while IFS=$'\t' read -r b cnt name; do
    printf '    %9s  %4s개  %s\n' "$(human "$b")" "$cnt" "$name"
  done
echo "  CPU 상위 프로세스"
ps -eo pcpu,pid,user,comm 2>/dev/null | tail -n +2 | sort -rn | head -6 | \
  while read -r cpu pid user comm; do
    printf '    %8s%%  %-8s %-10s %s\n' "$cpu" "$pid" "$user" "${comm##*/}"
  done
hr

echo "## GPU"
if command -v nvidia-smi >/dev/null 2>&1; then
  gq=$(timeout "$CMD_TIMEOUT" nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu --format=csv,noheader,nounits 2>/dev/null)
  if [ -z "$gq" ]; then
    echo "  [측정불가: nvidia-smi 조회 실패]"
  else
    printf '%s\n' "$gq" | while IFS=, read -r gname gused gtotal gutil gtemp; do
      gused=${gused// /}; gtotal=${gtotal// /}; gutil=${gutil// /}; gtemp=${gtemp// /}
      gpct=$(( gused * 100 / (gtotal > 0 ? gtotal : 1) ))
      row "VRAM" "(사용 ${gused}MiB/${gtotal}MiB, 여유 $((gtotal-gused))MiB — 사용률 ${gutil}%, ${gtemp}°C)" "$gpct" "$(level "$gpct" 85 95)"
      echo "    ${gname# }"
    done
    # 데스크톱 렉의 흔한 원인. VRAM 이 차면 컴포지터·브라우저 텍스처가 밀려난다. PSI 는 이걸 못 잡는다.
    read -r gu gt < <(printf '%s\n' "$gq" | head -1 | awk -F, '{gsub(/ /,"",$2); gsub(/ /,"",$3); print $2, $3}')
    if [ -n "${gt:-}" ] && [ "$gt" -gt 0 ] && [ $((gu * 100 / gt)) -ge 90 ]; then
      warn "VRAM ${gu}MiB/${gt}MiB 포화 — 데스크톱·브라우저가 버벅인다. 아래 점유 프로세스 확인"
    fi
    echo
    echo "  VRAM 점유 프로세스"
    gp=$(timeout "$CMD_TIMEOUT" nvidia-smi --query-compute-apps=pid,used_memory,process_name --format=csv,noheader 2>/dev/null)
    if [ -n "$gp" ]; then
      printf '%s\n' "$gp" | while IFS=, read -r p m nme; do
        printf '    %10s  %-8s %s\n' "${m# }" "${p// /}" "$(basename "${nme# }")"
      done
    else
      echo "    (compute 프로세스 없음 — 그래픽 전용 점유는 nvidia-smi 로 직접 확인)"
    fi
  fi
elif [ "$IS_MAC" -eq 1 ]; then
  gname=$(timeout "$CMD_TIMEOUT" system_profiler SPDisplaysDataType 2>/dev/null | awk -F': ' '/Chipset Model/{print $2; exit}')
  echo "    ${gname:-[측정불가: system_profiler 실패]}"
  if [ "$(uname -m)" = arm64 ]; then
    echo "    통합 메모리 — VRAM 이 따로 없다. GPU 메모리 압박은 위 메모리·스왑 수치에 포함된다"
  fi
else
  echo "  [측정불가: nvidia-smi 없음 — NVIDIA GPU 가 아니거나 드라이버 미설치]"
fi
hr

echo "## 브라우저 (Chrome 계열)"
# 본체(--type= 없는 프로세스)를 뿌리로 자식을 묶는다. 전체 합계만 보면 자동화 잔해가 사용자 브라우저로 오인된다.
PSA=$(ps -Ao pid=,ppid=,rss=,pcpu=,etime=,args= 2>/dev/null)
BR=$(printf '%s\n' "$PSA" | awk '
  {
    pid=$1; args=$0
    for (i = 1; i <= 5; i++) sub(/^ *[^ ]+ +/, "", args)
    exe=args; k=index(exe, " --"); if (k) exe=substr(exe, 1, k-1)
    if (exe !~ /(^|\/)(chrome|chromium|chromium-browser|chrome-headless-shell|headless_shell)$/ &&
        exe !~ /(Google Chrome|Chromium)( for Testing)?( Helper[^\/]*)?$/) next
    P[pid]=$2; R[pid]=$3; C[pid]=$4; E[pid]=$5; A[pid]=args
  }
  END {
    for (p in P) {
      r=p; while (P[r] in P) r=P[r]
      n[r]++; rs[r]+=R[p]; cs[r]+=C[p]
      if (A[p] ~ /--type=renderer/ && A[p] !~ /--extension-process/) rend[r]++
    }
    for (r in n) {
      a=A[r]; tag="-"
      if (match(a, /--user-data-dir=[^ ]+/)) {
        tag=substr(a, RSTART+16, RLENGTH-16); m=split(tag, seg, "/")
        tag=(m > 1 ? seg[m-1] "/" : "") seg[m]
      }
      printf "%s\t%s\t%s\t%d\t%d\t%.0f\t%.0f\t%s\t%s\n",
        (a ~ /--headless|--remote-debugging-(port|pipe)|--enable-automation/ ? "A" : "U"),
        E[r], r, n[r], rend[r]+0, rs[r]*1024, cs[r], (a ~ /--headless/ ? "headless" : "window"), tag
    }
  }')
if [ -z "$BR" ]; then
  echo "  실행 중인 Chrome 계열 프로세스 없음"
else
  for kind in U A; do
    printf '%s\n' "$BR" | awk -F'\t' -v k="$kind" '$1 == k {i++; p+=$4; t+=$5; r+=$6} END {if (i) printf "%d %d %d %.0f\n", i, p, t, r}' | \
      while read -r inst procs rend rss; do
        if [ "$kind" = U ]; then label="직접 연 브라우저"; else label="자동화 브라우저"; fi
        echo "    $label: 인스턴스 ${inst}개 · 프로세스 ${procs}개 · 렌더러 ${rend}개(탭 수 아님) · RSS $(human "$rss")"
      done
  done

  AUTO=$(printf '%s\n' "$BR" | awk -F'\t' '$1 == "A"' | sort -t$'\t' -k6 -rn)
  if [ -n "$AUTO" ]; then
    echo
    echo "  자동화 인스턴스 (에이전트/MCP 가 띄운 것 — 세션이 끝나도 남는다)"
    echo "    $(pad 가동 12) $(pad pid 8)    cpu       RSS  $(pad 종류 8) 프로필"
    printf '%s\n' "$AUTO" | head -30 | while IFS=$'\t' read -r _ etime pid _ _ rss cpu mode tag; do
      printf '    %-12s %-8s %5s%% %9s  %-8s %s\n' "$etime" "$pid" "$cpu" "$(human "$rss")" "$mode" "$tag"
    done
    n_auto=$(printf '%s\n' "$AUTO" | count)
    n_old=$(printf '%s\n' "$AUTO" | awk -F'\t' '$2 ~ /-/' | count)
    [ "$n_old" -gt 0 ] && warn "자동화 브라우저 ${n_old}개가 하루 넘게 살아 있음 — 종료되지 않은 잔해일 가능성"
    [ "$n_auto" -ge 3 ] && warn "자동화 브라우저 인스턴스 ${n_auto}개 상주 — 정리 대상인지 확인"
  fi

  # 단독으로 코어를 태우는 프로세스. swiftshader = GPU 없이 CPU 소프트웨어 렌더링.
  HOG=$(printf '%s\n' "$PSA" | awk '$4 >= 50 && $0 ~ /[Cc]hrom/ && $0 ~ /--type=|--user-data-dir=|\/chrome( |$)|Google Chrome/' | sort -k4 -rn | head -3)
  if [ -n "$HOG" ]; then
    echo
    echo "  CPU 50% 이상 점유"
    printf '%s\n' "$HOG" | while read -r pid _ _ cpu etime args; do
      sw=$(printf '%s' "$args" | grep -q swiftshader && echo " (swiftshader=CPU 소프트웨어 렌더링)")
      printf '    %5s%%  %-8s %-12s %s%s\n' "$cpu" "$pid" "$etime" "$(printf '%s' "$args" | grep -o -- '--type=[a-z-]*' | head -1)" "$sw"
      warn "Chrome 프로세스 pid $pid 가 CPU ${cpu}% 를 $etime 동안 점유 중"
    done
  fi
fi
hr
