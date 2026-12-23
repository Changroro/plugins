# Shared helpers. Sourced by collect.sh before any module.

WARNINGS=()
warn() { WARNINGS+=("$1"); }

# BSD wc 는 숫자 앞을 공백으로 채운다.
count() { wc -l | tr -d ' '; }

hr() { printf '%s\n' "──────────────────────────────────────────────────────────────────"; }

IS_MAC=0
[ "$(uname -s)" = Darwin ] && IS_MAC=1
[ "$IS_MAC" -eq 1 ] && LABEL_W=20

human() {
  if command -v numfmt >/dev/null 2>&1; then
    numfmt --to=iec --suffix=B --format='%.1f' -- "${1:-0}" 2>/dev/null || echo "?"
  else
    awk -v b="${1:-0}" 'BEGIN{split("B KB MB GB TB", u, " "); i=1; while (b >= 1024 && i < 5) {b /= 1024; i++} printf "%.1f%s", b, u[i]}'
  fi
}

# SSH 로 명령만 넘기면 로그인 셸 설정을 안 읽어 brew·colima 등이 설치돼 있어도 안 보인다.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/sbin:/sbin:$HOME/.local/bin"

# macOS has no coreutils timeout. Go binaries (docker) ignore a bare SIGALRM, so the
# child must be killed explicitly rather than relying on alarm+exec.
if ! command -v timeout >/dev/null 2>&1; then
  timeout() {
    perl -e 'my $t = shift; my $pid = fork // exit 125;
             exec @ARGV or exit 127 if !$pid;
             $SIG{ALRM} = sub { kill TERM => $pid; sleep 1; kill KILL => $pid; waitpid $pid, 0; exit 124 };
             alarm $t; waitpid $pid, 0; exit($? >> 8)' "$@"
  }
fi

# 권한이 없으면 journalctl 은 빈 결과를 준다. 그대로 세면 "오류 0건" 이 된다.
JOURNAL_OK=0
if command -v journalctl >/dev/null 2>&1 && [ -n "$(timeout "$CMD_TIMEOUT" journalctl --system -n 1 -q --no-pager 2>/dev/null)" ]; then
  JOURNAL_OK=1
fi
JOURNAL_NA="[측정불가: 시스템 로그(journal)를 읽을 수 없음 — 권한이 없거나 journalctl 없음]"

# Colima 만 있고 맥에 docker CLI 가 없어도 VM 안의 docker 로 잰다. timeout 은 셸 함수를 못 부르므로 파일로 둔다.
DOCKER_CMD="docker"
if ! command -v docker >/dev/null 2>&1 && command -v colima >/dev/null 2>&1; then
  mkdir -p "$WORK/bin"
  printf '#!/bin/sh\nexec colima ssh -- docker "$@" </dev/null\n' >"$WORK/bin/docker"
  chmod +x "$WORK/bin/docker"
  PATH="$PATH:$WORK/bin"
  DOCKER_CMD="colima ssh -- docker"
fi

# LC_ALL=C makes ${#s} a byte count, so each 3-byte hangul glyph is 2 columns wide.
pad() {
  local s=$1 target=$2 ascii multi dw n
  ascii=$(printf '%s' "$s" | tr -cd '\40-\176' | wc -c)
  multi=$(( (${#s} - ascii) / 3 ))
  dw=$(( ascii + multi * 2 ))
  n=$(( target - dw ))
  printf '%s' "$s"
  while [ "$n" -gt 0 ]; do printf ' '; n=$((n - 1)); done
}

gauge() {
  local pct=$1 filled i out=""
  [ "$pct" -gt 100 ] && pct=100
  [ "$pct" -lt 0 ] && pct=0
  filled=$(( (pct * WIDTH + 50) / 100 ))
  for ((i = 0; i < WIDTH; i++)); do
    if [ "$i" -lt "$filled" ]; then out+="█"; else out+="░"; fi
  done
  printf '%s' "$out"
}

# The mark trails the line because ⚠/✖ render one or two columns wide depending on
# the terminal font, which would shift every gauge that follows it out of alignment.
level() {
  local pct=$1 warn_at=$2 crit_at=$3
  if [ "$pct" -ge "$crit_at" ]; then echo "   ✖ 위험"
  elif [ "$pct" -ge "$warn_at" ]; then echo "   ⚠ 주의"
  else echo ""; fi
}

row() {
  local label=$1 detail=$2 pct=$3 mark=$4
  printf '%s %s %4d%%  %s%s\n' "$(pad "$label" "$LABEL_W")" "$(gauge "$pct")" "$pct" "$detail" "$mark"
}

# du prints a value even when it hits an unreadable subdir and exits non-zero, so
# branch on the output rather than the exit status or the failure marker doubles up.
size_of() {
  local out
  [ -e "$1" ] || { echo "-"; return; }
  out=$(timeout 30 du -sh "$1" 2>/dev/null | tail -1 | cut -f1)
  [ -n "$out" ] && echo "$out" || echo "[측정불가]"
}

# macOS APFS 의 파일별 메타데이터(xattr) 조회는 ext4보다 느리고, 홈 디렉터리는
# 보통 수백만 개의 작은 파일(시뮬레이터·node_modules·git worktree)로 차 있어
# 싱글스레드 du -d1 이 300초 안에 끝나지 않는다. dust(Rust, 멀티스레드 병렬
# 순회)가 있으면 같은 작업을 10배 이상 빠르게 끝낸다 — 없으면 원래 du로 동작.
# DU_TOOL 은 여기서 한 번만 정해둔다: du_tree 는 명령 치환 $(...) 서브셸
# 안에서 호출되므로, 그 안에서 DU_TOOL 을 설정해도 부모 셸에는 반영되지 않는다.
if command -v dust >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  DU_TOOL=dust
else
  DU_TOOL=du
fi

# 출력은 "바이트\t경로" (대상 디렉터리 자신 포함, du -d N 과 동일한 형태). 깊이를 늘려도 순회는 한 번이다.
du_tree() {
  local dir=$1 timeout_s=$2 depth=${3:-1}
  if [ "$DU_TOOL" = dust ]; then
    # -o b 는 숫자에 "B" 접미사를 붙인다 (예: "40960B") — rtrimstr 로 제거.
    timeout "$timeout_s" dust -x -d "$depth" -o b -j "$dir" 2>/dev/null | jq -r --arg d "$dir" '
      ((.size | rtrimstr("B")) + "\t" + $d),
      (.children[]? | recurse(.children[]?) | (.size | rtrimstr("B")) + "\t" + .name)
    ' 2>/dev/null
  else
    # 권한 없는 폴더가 하나만 있어도 du 는 1 로 끝난다. 부분 결과로 버릴 것은 타임아웃(124)뿐이다.
    local out rc
    out=$(mktemp "$WORK/du.XXXXXX")
    timeout "$timeout_s" du -xk -d "$depth" "$dir" 2>/dev/null >"$out"; rc=$?
    [ "$rc" -ne 124 ] && awk -F'\t' '{printf "%.0f\t%s\n", $1*1024, $2}' "$out"
    rm -f "$out"
  fi
}

# "바이트\t경로" 목록($DU_FILE)에서 parent 바로 아래 항목만 큰 순서로 n개.
children_of() {
  awk -F'\t' -v p="$1/" 'index($2, p) == 1 && index(substr($2, length(p) + 1), "/") == 0' "$DU_FILE" | sort -rn | head -"$2"
}

# $DU_FILE 에 이미 잰 크기가 있으면 그 바이트, 없으면 0. 같은 폴더를 두 번 훑지 않는다.
bytes_of() {
  awk -F'\t' -v p="$1" '$2 == p {b=$1} END {printf "%.0f", b}' "$DU_FILE"
}

# 10GB 이상인 디렉터리만 따라 내려간다. 상위 한 단계만 보이면 무엇이 큰지 알 수 없다.
drill() {
  local parent=$1 indent=$2 level=$3 b c
  children_of "$parent" 4 | while IFS=$'\t' read -r b c; do
    printf '%s%8s  %s\n' "$indent" "$(human "$b")" "${c#"$parent"/}"
    if [ "$level" -lt "$DRILL_DEPTH" ] && [ "$b" -ge 10737418240 ]; then
      drill "$c" "$indent    " $((level + 1))
    fi
  done
}

# "바이트\t경로" 를 큰 순서로 n개, 사람이 읽는 크기로 출력한다.
top_sizes() {
  local n=$1 skip=$2
  awk -F'\t' -v d="$skip" '$2 != d' | sort -rn | head -"$n" | while IFS=$'\t' read -r b p; do
    printf '    %8s  %s\n' "$(human "$b")" "$p"
  done
}

# 폴더 위쪽 두 단계에서 가장 최근 변경이 며칠 전인지. 전체를 훑지 않는 대신 깊은 곳만 바뀐 경우는 놓친다.
days_since() {
  local fmt=(-c %Y) m
  [ "$IS_MAC" -eq 1 ] && fmt=(-f %m)
  m=$(timeout 10 find "$1" -maxdepth 2 -print0 2>/dev/null | xargs -0 stat "${fmt[@]}" 2>/dev/null | sort -rn | head -1)
  [ -n "$m" ] && echo $(( ($(date +%s) - m) / 86400 )) || echo 0
}

# 실행만 되는 환경(.venv, node_modules)은 파일이 안 바뀌어 날짜로는 쓰는 중인지 알 수 없다.
# USE_TEXT: 프로세스 인자·작업 폴더, 예약 작업, 서비스 정의. USE_MOUNTS: 실행 중인 컨테이너가 연결한 폴더.
collect_usage() {
  USE_TEXT="$WORK/use_text"; USE_MOUNTS="$WORK/use_mounts"
  {
    ps -Awwo args= 2>/dev/null
    crontab -l 2>/dev/null | grep -v '^ *#'
    cat "$HOME"/.config/systemd/user/*.service /etc/systemd/system/*.service "$HOME"/Library/LaunchAgents/*.plist /Library/LaunchDaemons/*.plist 2>/dev/null
    if [ -d /proc/self ]; then
      for c in /proc/[0-9]*/cwd; do readlink "$c" 2>/dev/null; done
    elif command -v lsof >/dev/null 2>&1; then
      timeout 30 lsof -a -d cwd -u "$(id -un)" -Fn 2>/dev/null | sed -n 's/^n//p'
    fi
  } | sed "s|%h|$HOME|g; s|\$HOME|$HOME|g; s|~/|$HOME/|g" >"$USE_TEXT"
  : >"$USE_MOUNTS"
  if [ "${DOCKER_OK:-0}" -eq 1 ]; then
    # shellcheck disable=SC2046
    timeout "$CMD_TIMEOUT" docker inspect --format '{{range .Mounts}}{{println .Source}}{{end}}' $(timeout "$CMD_TIMEOUT" docker ps -q 2>/dev/null) 2>/dev/null \
      | grep '^/' | sort -u >"$USE_MOUNTS"
  fi
}

# 경로가 통째로 나올 때만 맞다고 본다(app 이 app-old 에 걸리지 않게).
in_use() {
  awk -v p="$1" '{s=$0; while (i = index(s, p)) {s = substr(s, i + length(p)); if (s !~ /^[A-Za-z0-9_.-]/) {f=1; exit}}} END {exit !f}' "$USE_TEXT" && return 0
  awk -v p="$1/" -v h="$HOME" '{m=$0 "/"} index(m, p) == 1 || (index(p, m) == 1 && length(m) > length(h) + 1) {f=1; exit} END {exit !f}' "$USE_MOUNTS"
}

ago() { [ "$1" -eq 0 ] && echo "오늘" || echo "$1일 전"; }

# 지운 파일을 프로세스가 열고 있으면 그 프로세스가 끝날 때까지 공간이 안 돌아오고, 폴더를 훑어도 안 보인다.
# 작은 파일 수백 개로 쌓이기도 해서 프로세스별로 더한다. storage 와 residue 를 함께 돌려도 한 번만 낸다.
held_files() {
  command -v lsof >/dev/null 2>&1 && [ ! -e "$WORK/held" ] || return 0
  timeout 60 lsof +c 0 -nP +L1 2>/dev/null | awk 'NR > 1 && $5 == "REG" && $10 !~ /^\/dev\/shm|^\/memfd/ {
    if ((k = $2 ":" $6 ":" $9) in seen) next
    seen[k]=1; p=$1 "(" $2 ")"; gsub(/\\x20/, " ", p); s[p]+=$7; n[p]++
  } END {for (p in s) if (s[p] >= 524288000) printf "%.0f\t%d\t%s\n", s[p], n[p], p}' | sort -rn | head -5 >"$WORK/held"
  [ -s "$WORK/held" ] || return 0
  echo "  지워졌는데 프로세스가 붙잡은 파일 (표시 크기 — 자리만 잡아 둔 빈 파일이면 실제는 훨씬 작다)"
  while IFS=$'\t' read -r b n p; do
    printf '    %9s  %s  파일 %s개\n' "$(human "$b")" "$p" "$n"
  done <"$WORK/held"
}

# docker 는 10진 단위(65.45MB, 1.9GB)로 출력한다.
docker_bytes() {
  awk -v v="$1" 'BEGIN {u=v; sub(/^[0-9.]+/, "", u); m=(u ~ /^[kK]/ ? 1e3 : u ~ /^M/ ? 1e6 : u ~ /^G/ ? 1e9 : u ~ /^T/ ? 1e12 : 1); printf "%.0f", (v+0)*m}'
}

# 정리 후보 한 건. grade: 1 안전 / 2 다시 받거나 빌드 / 3 내용 확인 / 9 지금 쓰는 중으로 보여 보류
# 여섯째 값 old 는 "오래 안 건드린 빌드 폴더" 묶음에 넣으라는 표시다.
CAND_MIN=${CAND_MIN:-209715200}
cand() {
  local grade=$1 bytes=$2 what=$3 note=$4 cmd=$5 tag=${6:-}
  [ "${bytes:-0}" -ge "$CAND_MIN" ] && printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$grade" "$bytes" "$what" "$note" "$cmd" "$tag" >>"$WORK/cand"
  return 0
}

# 원격·FUSE·메모리 마운트면 거짓. 응답 없는 NFS 에 걸리지 않게 경로를 건드리지 않고 마운트 표만 본다.
local_fs() {
  awk -v d="$1" '$2 == d {t=$3} END {exit (t != "" && t !~ /^(ext[234]|xfs|btrfs|zfs|f2fs|overlay)$/)}' /proc/mounts
}

# sshd 설정을 적용 순서대로 "키 값" 으로 편다. Include 는 그 자리에 펼치고, 조건부인 Match 아래는 뺀다.
# 읽을 수 없는 파일은 "?" 한 줄로 남긴다.
sshd_lines() {
  local k v p f
  [ -r "$1" ] || { echo "?"; return; }
  awk '{sub(/[ \t]*=[ \t]*/, " "); gsub(/"/, ""); k=tolower($1)}
    k == "match" {exit}
    k == "challengeresponseauthentication" {k="kbdinteractiveauthentication"}
    k ~ /^(include|port|passwordauthentication|permitrootlogin|kbdinteractiveauthentication|usepam)$/ {$1=k; print}' "$1" |
  while read -r k v; do
    if [ "$k" != include ]; then echo "$k ${v%% *}"; continue; fi
    for p in $v; do
      case "$p" in /*) ;; *) p="${1%/*}/$p" ;; esac
      if [ -d "${p%/*}" ] && [ ! -r "${p%/*}" ]; then echo "?"; continue; fi
      for f in $p; do [ -e "$f" ] && sshd_lines "$f"; done
    done
  done
}

# sshd 는 먼저 나온 값을 쓴다. 그 앞에 못 읽은 파일이 있으면 "?" 다.
sshd_value() {
  printf '%s\n' "$SSH_CONF" | awk -v k="$1" -v d="$2" '$1 == "?" || $1 == k {v=($1 == "?" ? "?" : tolower($2)); exit} END {print (v == "" ? d : v)}'
}

# 셸에 그대로 붙여 넣을 수 있는 경로.
q() { printf '%q' "$1"; }
