# ios

**iOS 앱의 빌드, 화면 확인, 아이폰 설치, TestFlight 배포를 명령 하나로 처리합니다.**

[마켓플레이스](../../README.md) · [플러그인 소스](.)

## 소개

네이티브 iOS·Swift 프로젝트를 위한 `ios-dev` 스킬과 `iosdev` 명령입니다. MobileBuildMCP, SimSlim, XcodeGen, devicectl, asc를 정해진 순서로 묶어서 부르므로 에이전트가 매번 절차를 새로 짜지 않습니다. SwiftUI, 결제, 위젯, 심사처럼 전문 지식이 필요한 일에는 다른 개발자들이 공개한 스킬 가운데 맞는 것을 골라 씁니다. 사람이 터미널에서 직접 써도 똑같이 동작합니다.

| 작업하는 곳 | 동작 |
|---|---|
| 맥북 | 그 자리에서 빌드 |
| SSH로 맥에 닿는 다른 PC | 켜져 있는 맥 중 한가한 쪽에 소스를 보내 빌드하고 화면을 가져옴 |
| SSH로 접속한 맥 안 | 맥에서와 같음. 서명은 전용 키체인 사용 |

## 설치

```text
/plugin marketplace add Changroro/plugins
/plugin install ios@changroro
```

```text
/ios:ios-dev
이 앱 빌드해서 화면 보여줘.
```

Codex에 설치한 스킬 호출은 `$ios:ios-dev`입니다.

## 새 맥 준비

"새 맥 준비해줘"라고 하면 에이전트가 `iosdev setup`을 실행합니다.

| 준비물 | 누가 |
|---|---|
| Xcode, [Homebrew](https://brew.sh) | 직접 설치 |
| 빌드 도구(Node, jq, XcodeGen, asc, SimSlim), iOS 시뮬레이터, 함께 쓰는 스킬 | `iosdev setup` |
| TestFlight용 인증 키와 서명 키체인 | [설정 문서](skills/ios-dev/references/setup.md)를 보고 한 번 |

맥이 아닌 PC에서는 처음 한 번 `iosdev setup <맥의 SSH 이름>`으로 빌드에 쓸 맥을 적습니다. 이미 있는 도구와 스킬은 건드리지 않습니다.

## 명령

| 하려는 일 | 명령 |
|---|---|
| 새 맥이나 PC 준비 | `iosdev setup` |
| 맥 상태와 빠진 준비물 확인 | `iosdev status` |
| 빌드 | `iosdev build` |
| 시뮬레이터에 띄우고 화면 찍기 | `iosdev run` |
| 테스트 | `iosdev test` |
| 화면 읽기와 조작 | `iosdev ui snapshot-ui`, `iosdev ui tap --element-ref e3` |
| 연결된 아이폰에 설치 | `iosdev device` |
| TestFlight 업로드 | `iosdev testflight`, 업로드 직전까지만 `--dry-run` |
| 맥에 만든 사본과 산출물 삭제 | `iosdev clean` |
| 2주 넘게 안 쓴 빌드 폴더 찾기 | `iosdev clean --old`, 지우려면 `--yes` |

## 동작 방식

- **맥 한 대에서 빌드는 하나씩** 돌고 나머지는 기다립니다.
- **앱마다 시뮬레이터 하나**를 만들어 SimSlim을 적용하고 계속 씁니다.
- 다른 PC에서 보낸 소스와 빌드 산출물은 맥의 `~/.iosdev`에만 둡니다. 맥에 있는 원래 프로젝트 폴더는 건드리지 않습니다.
- 빌드할 때마다 `~/.iosdev`에서 **2주 넘게 안 쓴 다른 앱의 빌드**를 지웁니다. 그 밖의 폴더는 `iosdev clean --old`가 목록만 보여 주고, `--yes`를 붙여야 지웁니다. IPA나 다른 파일이 섞인 폴더는 지우지 않습니다.
- TestFlight에 올릴 때 앱 버전과 빌드 번호를 함께 올립니다. 소스의 버전은 업로드가 끝난 뒤에 바뀝니다.
- 프로젝트마다 다른 값은 프로젝트의 `.iosdev` 파일에 적습니다. 대부분은 필요 없습니다.

## 함께 쓰는 스킬

어떤 일에 어떤 스킬을 쓰는지는 [스킬 문서의 표](skills/ios-dev/SKILL.md#which-skill-to-load-for-what)에, 설치하는 목록과 출처는 [skills.txt](skills/ios-dev/scripts/skills.txt)에 있습니다. 표에 없는 Apple 기능은 필요할 때 하나씩 설치합니다.

## 지원 범위

Xcode 27 이상, Apple Silicon 맥의 네이티브 앱을 대상으로 합니다. Unity·Flutter·React Native 프로젝트는 지원하지 않습니다. 아이폰 설치와 App Store 심사 제출은 사용자 승인을 받습니다.

## 라이선스

[MIT License](../../LICENSE).
