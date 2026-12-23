# system-checkup

**PC와 서버를 실측해 쉬운 말로 보고하고, 고른 것만 정리합니다.**

[마켓플레이스](../../README.md) · [플러그인 소스](.)

## 설치

```text
/plugin marketplace add Changroro/plugins
/plugin install system-checkup@changroro
```

## 사용

```text
맥이 느려졌어. 뭐가 문제야?
용량이 부족해. 정리할 것 찾아줘.
my-server 서버 상태 점검해줘.
```

직접 부를 때는 `/system-checkup:system-checkup` 입니다. 마지막 예의 `my-server`는 `~/.ssh/config`에 있는 호스트 이름입니다.

| 모듈 | 보는 것 |
|---|---|
| `storage` | 디스크, Docker, 큰 폴더, 임시 폴더, 번호가 붙은 정리 후보 |
| `memory` | 메모리·스왑, CPU, GPU, 브라우저 |
| `security` | 방화벽, 열린 포트, SSH 설정, SELinux, 원격 접속 도구 |
| `residue` | 실패한 서비스, 안 쓰는 패키지, 깨진 링크, 좀비 프로세스 |
| `health` | 재부팅·업데이트, 오류 로그, 온도, 소프트웨어 RAID, 디스크·배터리 상태 |

점검은 읽기만 합니다. 정리는 사용자가 번호를 고른 뒤에만 하고, `sudo`가 필요한 명령은 사용자에게 넘깁니다.

## 지원 범위

| 항목 | 지원 |
|---|---|
| 운영체제 | macOS, Ubuntu, Rocky Linux 8·9 (Windows 미지원) |
| 그 밖의 Linux | 대부분 동작하지만 업데이트·재부팅·패키지는 `[측정불가]`로 나올 수 있음 |
| 컨테이너 | Docker, Colima (Podman 미지원) |
| GPU | NVIDIA, Apple Silicon |
| 브라우저 | Chrome 계열 |
| 출력 언어 | 한국어 |

`dust`와 `jq`가 있으면 폴더 크기를 더 빨리 잽니다. 없으면 `du`를 씁니다.

## 라이선스

[MIT License](../../LICENSE).
