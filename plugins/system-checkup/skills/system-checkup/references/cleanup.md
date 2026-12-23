# 정리 안내

점검 결과를 보고 무언가를 지우거나 끄기 전에 읽는다. 지우는 것은 사용자가 대상을 확인한 것만.

## 안전 등급

| 등급 | 대상 |
|---|---|
| 안전 (재생성됨) | `docker builder prune`, `docker image prune`, `docker container prune`, `~/.cache/{pip,uv}`, `~/.npm/_cacache`, `~/.bun/install/cache`, `apt-get clean`, `journalctl --vacuum-time=7d`, 휴지통, 충돌 보고서, macOS `~/Library/Caches`·`~/Library/Developer/Xcode/DerivedData`·`brew cleanup` |
| 주의 (다시 받거나 다시 빌드하는 비용이 큼) | `~/.cache/huggingface`, `~/.cache/ms-playwright`, `~/.cache/puppeteer`, `docker image prune -a`, 빌드 산출물(`target/`, `node_modules`), macOS `~/Library/Developer/CoreSimulator` |
| 제안 금지 | 에이전트 대화 기록(`~/.claude/projects`, `~/.codex/sessions`)과 그 안의 `memory/` |
| 위험 (데이터가 사라짐) | Docker 볼륨, 시뮬레이터·에뮬레이터 기기, 배포용 파일(`.xcarchive`·`.ipa`·`.aab`)이 든 빌드 폴더, 커밋 안 한 파일이 있는 worktree, `~/Downloads` 등 사용자 데이터, 백업 프로그램 캐시, 임시 폴더 안의 결과물 |

스크립트의 등급과는 이렇게 맞물린다: 안전 → `안전`, 재생성 → `주의`, 확인 필요 → `위험`. `보류` 는 지우지 않는다.

## 순서와 함정

- **볼륨은 재생성되지 않는다.** 다시 만들어지는 것은 빈 볼륨이고, 안에 있던 DB 내용은 영구히 사라진다. `docker volume ls -f dangling=true` 로 목록을 보고, 0B 인 것과 캐시 성격(`node_modules`, 빌드 캐시)만 안전하다고 말한다. 나머지는 소속 묶음·크기·생성일을 보여 주고 사용자가 고르게 한다.
- **"안 쓰는 볼륨"이 실제로는 쓰는 것일 수 있다.** 그 볼륨을 쓰는 서비스가 지금 꺼져 있을 뿐인 경우다. compose 파일에 정의가 남아 있는지 확인한다.
- **익명 볼륨은 종료된 컨테이너보다 먼저 지운다.** 컨테이너를 먼저 지우면 그 컨테이너의 익명 볼륨(DB 데이터일 수 있음)이 "안 쓰는 볼륨"으로 넘어와 다음 볼륨 정리에 휩쓸린다.
- **종료된 컨테이너를 지워도 볼륨은 남는다.** 사라지는 것은 컨테이너 안에만 쓴 파일이다.
- **`uv cache clean` 은 `uv run` 프로세스가 떠 있으면 거부한다.** `--force` 는 실행 중인 서비스를 깨뜨릴 수 있다. 재부팅 직후나 서비스를 내린 뒤에 한다.
- **자동화 브라우저는 프로필 경로로 좁혀서 종료한다.** `--user-data-dir` 이 임시 프로필(`playwright_chromiumdev_profile-`, `agent-browser-chrome-`, `chrome-devtools-mcp`)인 본체 프로세스만 대상이다. 사용자가 직접 연 브라우저는 건드리지 않는다. 방금 뜬 것(1시간 이내)은 다른 세션이 쓰는 중일 수 있으니 남긴다. 본체를 잡고 있는 부모(node, agent-browser 데몬)도 함께 종료해야 다시 뜨지 않는다.
- **임시 폴더의 세션 폴더는 세 가지를 확인하고 지운다.** 그 세션이 켜져 있는지(`~/.claude/sessions/*.json` 의 pid), 프로세스가 작업 폴더나 인자로 쓰는지, 프로젝트 문서가 그 경로를 가리키는지.
- **지웠는데 붙잡힌 파일은 붙잡은 프로세스를 재시작해야 풀린다.** 재시작 전에 그 프로세스가 일하는 중인지 본다.
- **깨진 링크를 지우기 전에 종류를 본다.** `*.wants/` 안의 링크는 대상이 없어도 같은 이름의 유닛이 있으면 자동 시작에 쓰인다. 지우면 자동 시작이 꺼진다.
- **sudo 작업은 스크립트 하나로 묶는다.** 단계마다 무엇을 하는지 출력하게 하고, 사용자가 `! sudo bash <파일>` 로 한 번에 돌린다. `/etc/fstab` 을 고친 뒤에는 `findmnt --verify`, sshd 설정을 고친 뒤에는 `sshd -t` 를 넣는다.
- **zsh 에서 `path` 를 변수 이름으로 쓰지 않는다.** `PATH` 와 묶여 있어 명령을 전부 못 찾게 된다. 반복문은 `bash -c` 로 돌린다.
- **재부팅을 권하기 전에 임시 폴더를 알린다.** Linux 는 재부팅 때 `/tmp` 가 비워진다.
