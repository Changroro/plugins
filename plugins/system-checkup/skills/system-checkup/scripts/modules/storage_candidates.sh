# storage 의 마지막 단계: 지울 수 있는 것을 등급별로 모아 번호와 명령을 붙인다. 아무것도 지우지 않는다.
# storage.sh 가 만든 $DU_FILE(50MB 이상 폴더의 크기)만 읽고 홈을 다시 훑지 않는다.

# ── 캐시 ──
cache() { # 등급 경로 이름 명령
  cand "$1" "$(bytes_of "$2")" "$3" "$2" "${4:-rm -rf $(q "$2")}"
}
cache 1 "$HOME/.npm/_cacache" "npm 캐시" "npm cache clean --force"
cache 1 "$HOME/.bun/install/cache" "bun 캐시" "bun pm cache rm"
cache 1 "$HOME/.local/share/pnpm/store" "pnpm 저장소" "pnpm store prune"
cache 1 "$HOME/Library/pnpm/store" "pnpm 저장소" "pnpm store prune"
cache 2 "$HOME/.gradle/caches" "Gradle 캐시"
cache 2 "$HOME/.cargo/registry" "Cargo 패키지 캐시"
cache 2 "$HOME/go/pkg/mod" "Go 모듈 캐시" "go clean -modcache"
while IFS=$'\t' read -r b p; do
  n=${p##*/}
  case "$n" in
    uv) cand 1 "$b" "uv 캐시" "$p — uv run 이 떠 있으면 거부된다" "uv cache clean" ;;
    pip|yarn|go-build|typescript|node-gyp) cand 1 "$b" "$n 캐시" "$p" "rm -rf $(q "$p")" ;;
    deja-dup|duplicity|restic|borg|kopia|vorta|rclone)
      cand 3 "$b" "~/.cache/$n" "백업·동기화 프로그램의 데이터. 아직 올리지 않은 내용이 있을 수 있어 그 프로그램에서 정리" "ls -la $(q "$p")" ;;
    google-chrome*|chromium|mozilla|thumbnails|huggingface|torch|vllm|ms-playwright|puppeteer|selenium|electron|codex-runtimes|chrome-devtools-mcp|dotslash|pnpm|winetricks|nvidia)
      cand 2 "$b" "~/.cache/$n" "다시 받거나 만들어짐. 쓰는 프로그램을 끄고 지운다" "rm -rf $(q "$p")" ;;
    *) cand 3 "$b" "~/.cache/$n" "캐시 폴더지만 무엇인지 확인되지 않음" "ls -la $(q "$p")" ;;
  esac
done < <(children_of "$HOME/.cache" 100)

if [ "$IS_MAC" -eq 1 ]; then
  while IFS=$'\t' read -r b p; do
    n=${p##*/}
    case "$n" in
      Homebrew) cand 1 "$b" "Homebrew 다운로드 캐시" "$p" "brew cleanup -s" ;;
      *) cand 1 "$b" "앱 캐시 $n" "$p — 그 앱을 끄고 지운다" "rm -rf $(q "$p")" ;;
    esac
  done < <(children_of "$HOME/Library/Caches" 100)
  # App Store 앱과 일부 시스템 서비스는 캐시를 ~/Library/Caches 가 아니라 자기 컨테이너 안에 둔다.
  while IFS=$'\t' read -r b p; do
    n=${p#"$HOME/Library/Containers/"}; n=${n%%/*}
    note="$p — 그 앱을 끄고 지운다"
    [ "$n" = com.apple.CoreDevice.CoreDeviceService ] && note="아이폰에 앱을 설치할 때 쌓이는 파일. 앱마다 다음 설치가 한 번 느려짐. 설치 중이면 보류"
    cand 1 "$b" "앱 캐시 $n" "$note" "find $(q "$p") -mindepth 1 -delete"
  done < <(awk -F'\t' -v h="$HOME/Library/Containers/" 'index($2, h) == 1 && substr($2, length(h) + 1) ~ /^[^\/]+\/Data\/Library\/Caches$/' "$DU_FILE")
  while IFS=$'\t' read -r b p; do
    d=$(days_since "$p")
    cand 2 "$b" "Xcode 빌드 ${p##*/}" "마지막 변경 $(ago "$d"). 다음 빌드가 한 번 느려짐" "rm -rf $(q "$p")"
  done < <(children_of "$HOME/Library/Developer/Xcode/DerivedData" 100)
  cache 2 "$HOME/Library/Developer/Xcode/iOS DeviceSupport" "기기 디버깅 심볼(iOS)"
  cache 2 "$HOME/Library/Developer/Xcode/watchOS DeviceSupport" "기기 디버깅 심볼(watchOS)"
  cand 3 "$(bytes_of "$HOME/Library/Developer/Xcode/Archives")" "Xcode 아카이브" "배포한 앱의 충돌 분석 심볼이 들어 있음" "open $(q "$HOME/Library/Developer/Xcode/Archives")"

  if command -v xcrun >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    SIMS=$(timeout "$CMD_TIMEOUT" xcrun simctl list devices -j 2>/dev/null)
    while IFS=$'\t' read -r b udid state name; do
      if [ "$state" = Shutdown ]; then
        cand 3 "$b" "시뮬레이터 $name" "꺼져 있음. 안의 앱 데이터가 사라짐" "xcrun simctl delete $udid"
      else
        cand 9 "$b" "시뮬레이터 $name" "켜져 있음" "-"
      fi
    done < <(jq -r '.devices[][] | [(.dataPathSize // 0), .udid, .state, .name] | @tsv' <<<"$SIMS" 2>/dev/null)
    # 어떤 시뮬레이터도 쓰지 않는 런타임.
    while IFS=$'\t' read -r b id rt; do
      used=$(jq -r --arg r "$rt" '.devices[$r] // [] | length' <<<"$SIMS" 2>/dev/null)
      [ "$used" = 0 ] && cand 2 "$b" "시뮬레이터 런타임 ${rt##*.}" "이 런타임을 쓰는 시뮬레이터 없음. 필요하면 Xcode 에서 다시 받음" "xcrun simctl runtime delete $id"
    done < <(timeout "$CMD_TIMEOUT" xcrun simctl runtime list -j 2>/dev/null | jq -r '.[] | [(.sizeBytes // 0), .identifier, .runtimeIdentifier] | @tsv' 2>/dev/null)
  fi

  # VM 디스크 파일은 안에서 지워도 줄지 않는다. 할당량과 실제 사용량의 차이가 돌려받을 수 있는 몫이다.
  vm_b=$(bytes_of "$HOME/.colima/_lima/_disks/colima")
  if [ "$vm_b" -gt 0 ] && command -v colima >/dev/null 2>&1; then
    in_b=$(timeout "$CMD_TIMEOUT" colima ssh -- df -Pk /var/lib/docker 2>/dev/null </dev/null | awk 'NR == 2 {printf "%.0f", $3*1024}')
    [ -n "$in_b" ] && cand 1 "$((vm_b - in_b))" "Colima 디스크의 빈 공간" "파일 $(human "$vm_b") 중 VM 이 실제 쓰는 것은 $(human "$in_b"). 컨테이너·볼륨은 그대로. 회수량은 추정" "colima ssh -- sudo fstrim -v /var/lib/docker"
  fi
else
  cache 1 "$HOME/.local/share/Trash" "휴지통" "gio trash --empty"
  if command -v journalctl >/dev/null 2>&1; then
    j=$(journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGT]' | head -1)
    cand 1 "$(docker_bytes "${j:-0}")" "시스템 로그(journal)" "최근 7일만 남김" "sudo journalctl --vacuum-time=7d"
  fi
  if command -v dnf >/dev/null 2>&1; then
    cand 1 "$(du -sk /var/cache/dnf 2>/dev/null | awk '{printf "%.0f", $1*1024}')" "dnf 캐시" "/var/cache/dnf" "sudo dnf clean all"
  fi
  if command -v apt-get >/dev/null 2>&1; then
    cand 1 "$(du -sk /var/cache/apt/archives 2>/dev/null | awk '{printf "%.0f", $1*1024}')" "apt 다운로드 캐시" "/var/cache/apt/archives" "sudo apt-get clean"
  fi
fi

# ── Android 에뮬레이터 ──
while IFS=$'\t' read -r b p; do
  case "$p" in *.avd)
    n=${p##*/}; n=${n%.avd}
    if pgrep -f -- "[-@]avd $n|@$n" >/dev/null 2>&1; then
      cand 9 "$b" "Android 에뮬레이터 $n" "켜져 있음" "-"
    else
      cand 3 "$b" "Android 에뮬레이터 $n" "마지막 변경 $(ago "$(days_since "$p")"). 안의 앱 데이터가 사라짐" "avdmanager delete avd -n $(q "$n")"
    fi ;;
  esac
done < <(children_of "$HOME/.android/avd" 100)

# ── 에이전트 worktree ──
while IFS=$'\t' read -r b p; do
  [ -e "$p/.git" ] || continue
  dirty=$(git -C "$p" status --porcelain 2>/dev/null | count)
  d=$(days_since "$p")
  if [ "$d" -eq 0 ] || in_use "$p"; then
    cand 9 "$b" "worktree $p" "마지막 변경 $(ago "$d"), 커밋 안 한 파일 ${dirty}개" "-"
  else
    cand 3 "$b" "worktree $p" "마지막 변경 $(ago "$d"), 커밋 안 한 파일 ${dirty}개(있으면 git 이 삭제를 거부)" "git -C $(q "${p%%/.claude/worktrees/*}") worktree remove $(q "$p")"
  fi
done < <(awk -F'\t' '$2 ~ /\/\.claude\/worktrees\/[^\/]+$/' "$DU_FILE")

# ── 빌드 폴더 ──
# 숨김 폴더, ~/Library, 앱 묶음(.app) 안은 설치된 프로그램의 일부라 뺀다(nvm 의 node_modules 등). worktree 안은 위에서 셌다.
build_kind() { # 안전하게 다시 만들어지면 종류를, 단정할 수 없으면 "?" 를 낸다.
  local p=$1 up=${1%/*}
  case "${p##*/}" in
    DerivedData) echo "Xcode 빌드" ;;
    .build) [ -e "$up/Package.swift" ] && echo "Swift 빌드" || echo "?" ;;
    node_modules) [ -e "$up/package.json" ] && echo "npm 패키지" || echo "?" ;;
    .venv) [ -e "$up/pyproject.toml" ] || [ -e "$up/requirements.txt" ] && echo "Python 환경" || echo "?" ;;
    .next) echo "Next.js 빌드" ;;
    target) [ -e "$up/Cargo.toml" ] || [ -e "$up/pom.xml" ] && echo "Rust·Java 빌드" || echo "?" ;;
    build) git -C "$up" check-ignore -q "$p" 2>/dev/null && echo "빌드 결과" || echo "?" ;;
  esac
}
while IFS=$'\t' read -r b p; do
  [ "$b" -ge "$CAND_MIN" ] || continue
  if in_use "${p%/*}"; then
    cand 9 "$b" "$p" "실행 중인 프로그램·예약 작업·컨테이너가 이 프로젝트를 씀" "-"
    continue
  fi
  kind=$(build_kind "$p")
  d=$(days_since "$p")
  pack=$(timeout 10 find "$p" -maxdepth 4 \( -name '*.xcarchive' -o -name '*.ipa' -o -name '*.aab' \) -prune -print 2>/dev/null | head -1)
  if [ -n "$pack" ]; then
    cand 3 "$b" "$p" "배포용 파일이 들어 있음(${pack##*/}). 마지막 변경 $(ago "$d")" "rm -rf $(q "$p")"
  elif [ "$kind" = "?" ]; then
    cand 3 "$b" "$p" "빌드 결과로 보이나 단정할 근거 없음. 마지막 변경 $(ago "$d")" "rm -rf $(q "$p")"
  else
    [ "$d" -ge 14 ] && old=old || old=""
    cand 2 "$b" "$p" "$kind. 마지막 변경 $(ago "$d")" "rm -rf $(q "$p")" "$old"
  fi
done < <(sort -t$'\t' -k2 "$DU_FILE" | awk -F'\t' -v h="$HOME/" '
  index($2, h) != 1 {next}
  {r=substr($2, length(h)+1)}
  r ~ /^(\.|Library\/|snap\/)/ || r ~ /\.app\// || r ~ /\/\.claude\/worktrees\// {next}
  {n=split(r, a, "/"); hit=0
   for (i=1; i<n; i++) if (a[i] ~ /^(DerivedData|\.build|node_modules|\.venv|\.next|target|build)$/) hit=1}
  !hit && a[n] ~ /^(DerivedData|\.build|node_modules|\.venv|\.next|target|build)$/')

# ── 설치 파일 ──
# 에이전트 대화 기록(~/.claude/projects, ~/.codex/sessions)은 오래됐어도 후보로 내지 않는다.
sum_files() { xargs -0 du -k 2>/dev/null | awk '{s+=$1} END {printf "%.0f", s*1024}'; }
INSTALLERS=(-maxdepth 1 -type f \( -iname '*.dmg' -o -iname '*.pkg' -o -iname '*.iso' -o -iname '*.deb' -o -iname '*.rpm' -o -iname '*.AppImage' \))
cand 3 "$(find "$HOME/Downloads" "${INSTALLERS[@]}" -print0 2>/dev/null | sum_files)" "다운로드 폴더의 설치 파일" "$(find "$HOME/Downloads" "${INSTALLERS[@]}" 2>/dev/null | count)개. 마운트된 것은 꺼내고 지운다" "ls -lhS $(q "$HOME/Downloads")"

# ── Docker ──
if [ "$DOCKER_OK" -eq 1 ]; then
  while IFS='|' read -r t _ _ _ recl; do
    b=$(docker_bytes "${recl%% *}")
    case "$t" in
      "Build Cache") cand 1 "$b" "Docker 빌드 캐시" "다음 이미지 빌드가 느려짐" "$DOCKER_CMD builder prune" ;;
      "Local Volumes") cand 3 "$b" "Docker 미사용 볼륨" "DB 내용이 영구히 사라질 수 있음. 하나씩 확인" "$DOCKER_CMD volume ls -f dangling=true" ;;
    esac
  done <<<"$dfout"
  # system df 의 RECLAIMABLE 은 이미지끼리 공유하는 층까지 더해 크게 나온다. 컨테이너가 없는 이미지의 고유 용량만 센다.
  img_b=0
  while read -r used uniq; do
    [ "$used" = 0 ] && img_b=$((img_b + $(docker_bytes "$uniq")))
  done < <(timeout "$((CMD_TIMEOUT * 2))" docker system df -v --format '{{range .Images}}{{println .Containers .UniqueSize}}{{end}}' 2>/dev/null)
  cand 2 "$img_b" "Docker 미사용 이미지" "컨테이너가 없는 이미지. 다시 받거나 빌드해야 함" "$DOCKER_CMD image prune -a"
fi

echo "## 정리 후보 ($(human "$CAND_MIN") 이상 — 이 스크립트는 아무것도 지우지 않습니다)"
if [ "$WITH_DU" -eq 0 ]; then
  echo "  [측정 안 함: --quick — 폴더 크기를 재지 않아 일부만 나옵니다]"
fi
if [ ! -s "$WORK/cand" ]; then
  echo "  없음"
else
  sort -t$'\t' -k1,1n -k2,2rn "$WORK/cand" | awk -F'\t' '
    function h(b,  u, i) {split("B KB MB GB TB", u, " "); i=1; while (b >= 1024 && i < 5) {b /= 1024; i++} return sprintf("%.1f%s", b, u[i])}
    {line[NR]=$0; sum[$1]+=$2; cnt[$1]++}
    END {
      name[1]="안전 — 저절로 다시 생김"; name[2]="재생성 — 다시 받거나 빌드하는 시간이 듦"
      name[3]="확인 필요 — 되살릴 수 없는 내용이 있을 수 있음"; name[9]="보류 — 지금 쓰는 중으로 보임 (번호 없음)"
      printf "  합계(상한): 안전 %s · 재생성 %s · 확인 필요 %s · 보류 %s\n", h(sum[1]), h(sum[2]), h(sum[3]), h(sum[9])
      for (i=1; i<=NR; i++) {
        split(line[i], f, "\t")
        if (f[1] != g) {g=f[1]; printf "\n  [%s] %d건\n", name[g], cnt[g]}
        if (g == 9) printf "      %8s  %s  (%s)\n", h(f[2]), f[3], f[4]
        else printf "  %3d %8s  %s\n                %s\n                $ %s\n", ++no, h(f[2]), f[3], f[4], f[5]
        if (f[6] == "old") {olds=olds " " no; oldb+=f[2]}
      }
      if (olds) printf "\n  묶음 — 2주 넘게 안 건드린 빌드 폴더 %s:%s\n", h(oldb), olds
    }'
  echo
  echo "  실제로 늘어나는 여유는 이보다 작을 수 있다: 복제본·하드링크를 나눠 쓰는 파일은 한쪽을 지워도 공간이 남는다"
fi
hr
