# storage: 디스크, Docker, 용량 상위 디렉터리, 홈 밖, 임시 폴더, 번호 붙은 정리 후보

# 느린 순회는 여기서 한꺼번에 띄우고, 출력할 차례에 기다린다. 홈은 한 번만 훑고 뒤의 모든 항목이 그 결과를 쓴다.
DU_FILE="$WORK/home"
: >"$DU_FILE"; : >"$WORK/cand"
FULL_SCAN=0
[ "$TARGET_DIR" = "$HOME" ] && FULL_SCAN=1
TMP_DIRS=(/tmp)
[ "$IS_MAC" -eq 1 ] && TMP_DIRS=(/private/tmp "${TMPDIR%/}")
if [ "$WITH_DU" -eq 1 ]; then
  du_tree "$TARGET_DIR" "$DU_TIMEOUT" 7 | awk -F'\t' -v d="$TARGET_DIR" '$1 >= 52428800 || $2 == d' >"$DU_FILE" & DU_JOBS=$!
  if [ "$FULL_SCAN" -eq 1 ]; then
    for i in "${!TMP_DIRS[@]}"; do
      du_tree "${TMP_DIRS[$i]}" 120 3 >"$WORK/tmp.$i" & DU_JOBS="$DU_JOBS $!"
    done
    if [ "$IS_MAC" -eq 1 ]; then
      OUT_DIRS=(/Applications /Library /opt /usr/local /private/var /private/tmp /System/Library/AssetsV2 /Users/Shared)
    else
      # 서버는 /data·/app 이나 다른 사용자 홈에 쌓인다. 내 홈이 든 폴더는 겹치므로 그 안의 형제 폴더만 잰다.
      OUT_DIRS=()
      parent=${HOME%/*}
      for d in /* ${parent:+"$parent"/*}; do
        case "$d" in /proc|/sys|/dev|/run|/boot|/lost+found) continue ;; esac
        case "$HOME/" in "$d"/*) continue ;; esac
        local_fs "$d" && [ -d "$d" ] && [ ! -L "$d" ] && OUT_DIRS+=("$d")
      done
    fi
    # out.h 는 홈과 같은 파티션, out.r 은 루트 파티션, out.o 는 그 밖. 합계는 같은 파티션끼리만 맞춘다.
    fs_of() { df -Pk "$1" 2>/dev/null | awk 'NR == 2 {print $6}'; }
    HOME_FS=$(fs_of "$HOME")
    out_file() {
      local g=h m
      if [ "$IS_MAC" -eq 0 ]; then
        m=$(fs_of "$1")
        if [ "$m" = "$HOME_FS" ]; then g=h; elif [ "$m" = / ]; then g=r; else g=o; fi
      fi
      echo "$WORK/out.$g.${1//\//_}"
    }
    if [ "$IS_MAC" -eq 1 ]; then
      # 브라우저가 실행될 때마다 만드는 앱 복제본. 원본과 공간을 나눠 쓰는데 du 는 매번 전부 센다.
      timeout 120 du -xsk "${TMPDIR%/*/}"/X/*.code_sign_clone 2>/dev/null | awk '{s+=$1} END {printf "%.0f", s*1024}' >"$WORK/clones" & DU_JOBS="$DU_JOBS $!"
    fi
    for d in "${OUT_DIRS[@]}"; do
      [ -d "$d" ] || continue
      timeout "$DU_TIMEOUT" du -xsk "$d" 2>/dev/null | awk -F'\t' '{printf "%.0f\t%s\n", $1*1024, $2}' >"$(out_file "$d")" & DU_JOBS="$DU_JOBS $!"
    done
  fi
fi

echo "## 디스크 (로컬 물리 볼륨)"
DF_ERR=$(mktemp)
DF_OUT=$(df -B1 --output=source,fstype,size,used,avail,pcent,target 2>"$DF_ERR" | tail -n +2)
if [ -z "$DF_OUT" ]; then
  # BSD df has no fstype column; mount(8) is the only place it appears.
  MNT=$(mount 2>/dev/null)
  DF_OUT=$(df -k 2>"$DF_ERR" | awk 'NR>1 {t=$9; for (i=10; i<=NF; i++) t=t" "$i; printf "%s %.0f %.0f %.0f %s %s\n", $1, $2*1024, $3*1024, $4*1024, $5, t}' \
    | while read -r src rest; do
        fstype=$(awk -v s="$src" '$1 == s {sub(/^.*\(/, ""); sub(/[,)].*$/, ""); print; exit}' <<<"$MNT")
        echo "$src ${fstype:-?} $rest"
      done)
fi
RO_MNT=$(mount 2>/dev/null | awk '/[(, ]read-only[,)]/ {print $1}')
if [ -z "$DF_OUT" ]; then
  echo "  [측정불가: df 실패]"
else
  while read -r src fstype size used avail pcent target; do
    case "$src" in /dev/*) ;; *) continue ;; esac
    case "$target" in /boot/efi|/snap/*|/System/Volumes/[!D]*|/Volumes/Recovery|/Library/Developer/CoreSimulator/Volumes/*|/private/var/run/com.apple.security.cryptexd/*) continue ;; esac
    # 읽기 전용(설치용 DMG, ISO, 봉인된 macOS 시스템 볼륨)은 꽉 차 있는 것이 정상이다.
    case "$fstype" in iso9660|squashfs|udf) continue ;; esac
    grep -qxF "$src" <<<"$RO_MNT" && continue
    pct=${pcent%\%}
    row "$target" "($(human "$used")/$(human "$size"), 여유 $(human "$avail"))" "$pct" "$(level "$pct" 80 90)"
    [ "$pct" -ge 80 ] && warn "디스크 $target ${pct}% 사용 — 여유 $(human "$avail")"
  done <<<"$DF_OUT"

  NET=$(echo "$DF_OUT" | awk '$1 !~ /^\/dev\// && $2 ~ /^(fuse|nfs|cifs|smb|sshfs)/')
  if [ -n "$NET" ]; then
    echo
    echo "  원격/FUSE 마운트 (로컬 디스크를 쓰지 않음)"
    while read -r src fstype size used avail pcent target; do
      printf '    %-34s %5s  %s / %s\n' "$target" "$pcent" "$(human "$used")" "$(human "$size")"
    done <<<"$NET"
  fi
fi

# A dead FUSE mount only ever surfaces on stderr, so it would vanish silently otherwise.
BROKEN=$(grep -i 'transport endpoint is not connected\|permission denied\|no such device' "$DF_ERR" || true)
if [ -n "$BROKEN" ]; then
  echo
  echo "  ⚠ 접근 불가 마운트"
  echo "$BROKEN" | sed 's/^df: /    /'
  warn "깨진 마운트 감지 — '접근 불가 마운트' 항목 참조"
fi
rm -f "$DF_ERR"

# 용량이 남아도 inode 가 바닥나면 "No space left on device" 가 난다.
if [ "$IS_MAC" -eq 0 ]; then
  while read -r ipct target; do
    warn "inode $target ${ipct}% 사용 — 용량이 남아도 파일을 더 못 만든다"
  done < <(df -iP 2>/dev/null | awk '$1 ~ /^\/dev\// && $5+0 >= 80 {print $5+0, $6}')
fi

if command -v lsblk >/dev/null 2>&1; then
  echo
  echo "  블록 장치"
  lsblk -d -e 7 -o NAME,SIZE,ROTA,MODEL --noheadings 2>/dev/null | sed 's/^/    /'
fi
hr

DOCKER_OK=0
if [ "$WITH_DOCKER" -eq 1 ] && [ "$FULL_SCAN" -eq 1 ]; then
  echo "## Docker"
  if ! command -v docker >/dev/null 2>&1; then
    echo "  [미설치]"
  elif ! timeout "$CMD_TIMEOUT" docker info >/dev/null 2>&1; then
    echo "  [측정불가: 데몬이 응답하지 않거나 권한 부족]"
    warn "Docker 데몬에 접근할 수 없어 컨테이너 용량을 점검하지 못함"
  else
    DOCKER_OK=1
    root=$(timeout "$CMD_TIMEOUT" docker info --format '{{.DockerRootDir}}' 2>/dev/null)
    dfout=$(timeout "$CMD_TIMEOUT" docker system df --format '{{.Type}}|{{.TotalCount}}|{{.Active}}|{{.Size}}|{{.Reclaimable}}' 2>/dev/null)
    if [ -z "$dfout" ]; then
      echo "  [측정불가: docker system df 실패 또는 타임아웃]"
      warn "docker system df 실패 — Docker 용량 미측정"
    else
      printf '  %-14s %7s %7s %12s %16s\n' "TYPE" "TOTAL" "ACTIVE" "SIZE" "RECLAIMABLE"
      echo "$dfout" | while IFS='|' read -r t total active size recl; do
        printf '  %-14s %7s %7s %12s %16s\n' "$t" "$total" "$active" "$size" "$recl"
      done
      echo "  root: ${root:-?}"
    fi

    running=$(timeout "$CMD_TIMEOUT" docker ps -q 2>/dev/null | count)
    allc=$(timeout "$CMD_TIMEOUT" docker ps -aq 2>/dev/null | count)
    dangling=$(timeout "$CMD_TIMEOUT" docker images -f dangling=true -q 2>/dev/null | count)
    dangvol=$(timeout "$CMD_TIMEOUT" docker volume ls -f dangling=true -q 2>/dev/null | count)
    echo "  컨테이너 실행 ${running} / 전체 ${allc}   dangling 이미지 ${dangling}개   미사용 볼륨 ${dangvol}개"

    echo
    echo "  용량 상위 컨테이너 (쓰기 레이어 / 가상 크기)"
    ctop=$(timeout "$CMD_TIMEOUT" docker ps -as --format '{{.Size}}\t{{.Names}}\t{{.Status}}' 2>/dev/null | sort -rh | head -5)
    [ -n "$ctop" ] && echo "$ctop" | sed 's/^/    /' || echo "    [측정불가: docker ps -as 실패 또는 타임아웃]"

    echo "  용량 상위 볼륨 (링크 0 = 어떤 컨테이너도 참조하지 않음)"
    vtop=$(timeout "$((CMD_TIMEOUT * 2))" docker system df -v 2>/dev/null \
      | awk '/^VOLUME NAME/{f=1;next} /^Build cache/{f=0} f && NF>=3 {printf "%s\t%s\t링크 %s\n", $3, $1, $2}' \
      | sort -rh | head -5)
    if [ -n "$vtop" ]; then
      echo "$vtop" | sed 's/^/    /'
    else
      echo "    [측정불가: docker system df -v 실패 또는 타임아웃]"
      warn "볼륨별 용량 미측정 — 어떤 볼륨이 큰지 확인하지 못함"
    fi
  fi
  hr
fi

if [ "$WITH_DU" -eq 1 ]; then
  # shellcheck disable=SC2086
  wait $DU_JOBS
  echo "## 용량 상위 디렉터리 — $TARGET_DIR (같은 파일시스템만)"
  DRILL_DEPTH=4
  total_b=$(bytes_of "$TARGET_DIR")
  if [ "$total_b" -eq 0 ]; then
    echo "  [측정불가: ${DU_TOOL}가 ${DU_TIMEOUT}초 안에 끝나지 않음 — 부분 결과는 신뢰할 수 없어 버림]"
    warn "$TARGET_DIR 용량 미측정 (${DU_TOOL} 타임아웃)"
  else
    echo "  합계 $(human "$total_b")  (측정도구: $DU_TOOL)"
    children_of "$TARGET_DIR" 14 | while IFS=$'\t' read -r b p; do
      printf '    %8s  %s\n' "$(human "$b")" "$p"
    done
    if [ "$IS_MAC" -eq 1 ] && ! ls "$HOME/.Trash" >/dev/null 2>&1; then
      echo "  [측정불가: 휴지통·사진·메일·앱별 데이터(~/Library/Containers) — 터미널에 전체 디스크 접근 권한이 없음]"
      warn "전체 디스크 접근 권한이 없어 앱별 데이터를 못 쟀음 — 수십 GB 가 빠질 수 있음"
    fi

    BIG=$(children_of "$TARGET_DIR" 5 | awk -F'\t' '$1 >= 10737418240')
    if [ -n "$BIG" ]; then
      echo
      echo "  10GB 이상 폴더의 안쪽 (큰 것만 따라 내려감)"
      while IFS=$'\t' read -r b p; do
        echo "    ${p#"$TARGET_DIR"/}/"
        drill "$p" "      " 2
      done <<<"$BIG"
    fi
  fi
  hr
fi

if [ "$WITH_DU" -eq 1 ] && [ "$FULL_SCAN" -eq 1 ]; then
  echo "## 홈 밖"
  read -r HOME_FS_USED HOME_MNT <<<"$(df -Pk "$HOME" 2>/dev/null | awk 'NR == 2 {printf "%.0f %s", $3*1024, $6}')"
  cat "$WORK"/out.* 2>/dev/null | sort -rn | while IFS=$'\t' read -r b p; do
    [ "$b" -ge 104857600 ] && printf '    %8s  %s\n' "$(human "$b")" "$p"
  done
  # 조용히 빠지면 그 몫이 "설명 안 됨" 으로 둔갑한다.
  out_missing=""
  for d in "${OUT_DIRS[@]}"; do
    [ -d "$d" ] && [ ! -s "$(out_file "$d")" ] && out_missing="$out_missing $d"
  done
  if [ -n "$out_missing" ]; then
    echo "    [측정불가: 시간 초과 —$out_missing]"
    warn "홈 밖에서 못 잰 폴더가 있음:$out_missing — 아래 '설명 안 됨' 에 섞여 있음"
  fi
  # 홈이 별도 파티션이면 루트와 더하고 빼는 것이 의미가 없다.
  if [ "$total_b" -gt 0 ]; then
    case "$HOME_MNT" in /|/System/Volumes/Data)
      out_b=$(cat "$WORK"/out.h.* 2>/dev/null | awk -F'\t' '{s+=$1} END {printf "%.0f", s}')
      clone_b=$(cat "$WORK/clones" 2>/dev/null)
      if [ "${clone_b:-0}" -ge 1073741824 ]; then
        out_b=$((out_b - clone_b))
        echo "  /private/var 중 $(human "$clone_b") 는 브라우저 실행용 복제본 — 앱 본체와 공간을 나눠 써서 아래 합계에서 뺌"
      fi
      rest=$((HOME_FS_USED - total_b - out_b))
      if [ "$rest" -ge 0 ]; then
        echo "  볼륨 사용 $(human "$HOME_FS_USED") = 홈 $(human "$total_b") + 홈 밖 $(human "$out_b") + 설명 안 됨 $(human "$rest")"
        echo "    (설명 안 됨 = 권한이 없어 못 읽은 폴더, 스냅샷, 아래의 붙잡힌 파일, 파일시스템 자체 사용분)"
      else
        echo "  볼륨 사용 $(human "$HOME_FS_USED"), 잰 폴더의 합은 이보다 $(human "$((-rest))") 큼 — 복제본·하드링크가 여러 번 세어짐"
      fi
    ;; *)
      root_used=$(df -Pk / 2>/dev/null | awk 'NR == 2 {printf "%.0f", $3*1024}')
      root_b=$(cat "$WORK"/out.r.* 2>/dev/null | awk -F'\t' '{s+=$1} END {printf "%.0f", s}')
      echo "  루트(/) 사용 $(human "$root_used") 중 위에서 잰 폴더 $(human "$root_b") — 홈은 별도 파티션($HOME_MNT)"
      echo "    (차이는 권한이 없어 못 읽은 폴더, 붙잡힌 파일, 파일시스템 자체 사용분)"
    ;; esac
  fi
  if [ "$IS_MAC" -eq 1 ]; then
    # 스왑은 별도 볼륨이라 위 합계에 안 잡히지만 같은 디스크의 여유를 깎는다.
    vm_used=$(df -k /System/Volumes/VM 2>/dev/null | awk 'NR == 2 {printf "%.0f", $3*1024}')
    if [ "${vm_used:-0}" -ge 1073741824 ]; then
      echo "  macOS 스왑 볼륨 $(human "$vm_used") — 위 합계와 별도. 재시동하면 비워짐"
      [ "$vm_used" -ge 10737418240 ] && warn "macOS 스왑이 디스크 $(human "$vm_used") 를 차지 — 재시동하면 돌아오고, 계속 커지면 메모리 부족"
    fi
    n_snap=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c '^com\.apple')
    [ "$n_snap" -gt 0 ] && echo "  Time Machine 로컬 스냅샷 ${n_snap}개 — 파일을 지워도 스냅샷이 사라질 때까지 여유가 안 늘 수 있음"
  fi
  held_files
  hr

  # 에이전트 세션·테스트·자동화 브라우저가 여기에 쌓고 치우지 않는다. 홈 집계에는 안 잡힌다.
  echo "## 임시 폴더"
  collect_usage
  for i in "${!TMP_DIRS[@]}"; do
    t=${TMP_DIRS[$i]}
    [ -d "$t" ] || continue
    t_total=$(awk -F'\t' -v d="$t" '$2 == d {print $1; exit}' "$WORK/tmp.$i")
    if [ -z "$t_total" ]; then
      echo "  $t  [측정불가: 타임아웃]"
      continue
    fi
    echo "  $t  합계 $(human "$t_total")"
    awk -F'\t' -v p="$t/" '{r=substr($2, length(p)+1)} index($2, p) == 1 && r !~ /\//' "$WORK/tmp.$i" | top_sizes 6 "$t"
    [ "$t_total" -ge 10737418240 ] && warn "임시 폴더 $t 가 $(human "$t_total") — 끝난 세션·테스트의 잔해일 가능성"
    # Claude 세션은 claude-<uid>/<묶음>/<세션> 세 단계 아래에 있다. 통째로 지우면 켜진 세션이 깨지므로 세션 단위로 낸다.
    awk -F'\t' -v p="$t/" -v m="$CAND_MIN" '$1 >= m && index($2, p) == 1 {
      r=substr($2, length(p)+1); n=split(r, a, "/")
      if ((a[1] ~ /^claude-[0-9]+$/) ? n == 3 : n == 1) print}' "$WORK/tmp.$i" | while IFS=$'\t' read -r b p; do
      [ -O "$p" ] || continue
      d=$(days_since "$p")
      if [ "$d" -eq 0 ] || in_use "$p"; then
        cand 9 "$b" "임시 폴더 $p" "하루 안에 바뀌었거나 실행 중인 프로그램이 씀" "-"
      else
        cand 3 "$b" "임시 폴더 $p" "마지막 변경 ${d}일 전. 안에 옮겨 둘 결과물이 있는지 확인" "rm -rf $(q "$p")"
      fi
    done
  done
  hr
fi

[ "$FULL_SCAN" -eq 1 ] && . "$HERE/modules/storage_candidates.sh"
