---
name: ios-dev
description: MUST use this skill for any native iOS/Swift app work, on the Mac itself or from another PC that reaches a Mac over SSH - building, testing, debugging, simulator or iPhone verification, TestFlight, and App Store release. Triggers on "iOS 앱", "Xcode", "시뮬레이터", "실기기", "내 폰에 설치", "TestFlight", "배포", "앱스토어", "맥에서 빌드", "새 맥 준비", "asc". One bundled command, iosdev, prepares a new Mac, picks the Mac, syncs the source, and runs MobileBuildMCP, SimSlim, XcodeGen, devicectl, and asc in the right order; the skill also says which specialist skill (SwiftUI, StoreKit, WidgetKit, asc-*, build speed) to load for each kind of work. Use this instead of ios-simulator or asc-xcode-build for building, running, and archiving.
---

# iOS Development

Everything that touches Xcode goes through one command:

```bash
<skill-dir>/scripts/iosdev <command>      # run it inside the app project
```

It behaves the same in all three setups, so do not ask which one applies:

| Where the agent runs | What `iosdev` does |
|---|---|
| On the Mac | Builds right there |
| On another PC (Linux, ...) that reaches Macs over SSH | Picks a Mac that is on and least busy, copies the source to `~/.iosdev/` there, builds, brings screenshots back |
| In an SSH session on the Mac | Same as on the Mac, signing with the dedicated keychain |

First time on a machine, or when `status` reports something missing: run `iosdev setup`. On a PC that is not a Mac, name the Macs the first time: `iosdev setup <ssh-host> ...`. It installs the tools and the skills listed below, skips what is already there, and prints what only the user can do (Xcode, logins, passwords). Relay those steps, wait, and run it again until it reports ready. TestFlight signing is a separate one-time step: [references/setup.md](references/setup.md).

## Commands

| Goal | Command |
|---|---|
| Prepare a new Mac or PC | `iosdev setup [ssh-host ...]` |
| See which Macs are usable and what is missing | `iosdev status` |
| Compile check | `iosdev build` |
| Launch on the simulator and get a screenshot | `iosdev run [-- app launch args]` |
| Tests | `iosdev test [-only-testing:Target/Class]` |
| Screenshot of the current screen | `iosdev shot [name]` |
| Read and drive the UI | `iosdev ui snapshot-ui`, `iosdev ui tap --element-ref e3`, `iosdev ui swipe ...` |
| Anything else MobileBuildMCP does (LLDB, coverage, logs) | `iosdev mbm <args>`, listed by `iosdev mbm --help` |
| Install and launch on the user's iPhone | `iosdev device [-- app launch args]` |
| Upload to TestFlight | `iosdev testflight [patch\|minor\|major\|same\|X.Y.Z] [--dry-run]` |
| Remove what this project left on the Mac | `iosdev clean` |
| Find build folders no project has used for two weeks | `iosdev clean --old`, delete them with `--yes` |

What it takes care of, so do not redo it by hand:

- **One build per Mac.** Parallel sessions queue instead of overloading it. A waiting command is not stuck.
- **One simulator per app**, named after the scheme, created when missing and slimmed with SimSlim. Never use or stop another app's simulator. A simulator named with `SIMULATOR` in `.iosdev` belongs to the user: it is never created or shut down.
- **The same Mac for the next command**, so `ui` and `shot` see what `run` launched, and builds stay incremental. It moves only when that Mac gets busy or goes offline.
- **Generated projects.** `project.yml` is turned into an Xcode project with XcodeGen on every run. Edit `project.yml`, never the generated project.

- **Its own old builds.** Each build removes what `iosdev` kept for other apps that have not been built for two weeks.

Edit source only in the original project. The copy under `~/.iosdev/` on the Mac is overwritten on every run.

From another PC, folders that git ignores, `.env*`, and key files are not sent. If a build misses a file from such a folder, list the folder in `SYNC_INCLUDE`; list large unrelated folders in `SYNC_EXCLUDE`.

Project-specific values go in an optional `.iosdev` file at the project root (`KEY=value`; `iosdev help` lists the keys). Most projects need none.

## How to work

1. Read the code before launching anything. A cause that is visible in code does not need a simulator, and never needs the user's iPhone.
2. After a change that affects the screen: `iosdev run`, open the screenshot, and look at it. Report overlapping, cropped, or unreadable UI as a bug even when the user did not ask.
3. Fix the diagnostics a build returns. Do not re-run a build to see whether it passes.
4. If `iosdev` fails, report its message and fix the cause. Do not fall back to raw `xcodebuild`, `simctl`, or a hand-written signing script.

### Do not leave builds behind

A build folder takes 0.5 to 5 GB, and nothing else ever deletes it.

- Never make a build folder of your own: no `-derivedDataPath`, no `build/` or `DerivedData/` per task, branch, or worktree. `iosdev` keeps one per app and reuses it.
- When the user is done with an app for now, run `iosdev clean` in it.
- When `iosdev` warns about low disk space, or the user asks to free space, run `iosdev clean --old`. Show the user the list and run it with `--yes` once they agree. If they pick only some, delete just those folders. It lists only folders Xcode can rebuild; folders that also hold an IPA, an archive, or other files are shown separately and never deleted.

Never open a simulator window (`Simulator.app`, `iosdev mbm simulator open`); the user watches in Device Hub. Never `killall`; stop only processes you started. Do not run an Android emulator and an iOS simulator at the same time on one Mac.

## Which skill to load for what

`iosdev` runs things; these skills know how to write and release them. Load the one that matches before writing the code or doing the step, and only that one. `iosdev setup` installs all of them.

| Work | Skill |
|---|---|
| SwiftUI screens | `swiftui-pro`; motion: `swiftui-animation`; drag, swipe, pinch: `swiftui-gestures`; glass effects: `swiftui-liquid-glass`; web content: `swiftui-webkit`; UIKit views: `swiftui-uikit-interop` |
| Saved data (SwiftData) | `swiftdata-pro` |
| async/await, actors, Swift 6 errors | `swift-concurrency` |
| Server requests | `ios-networking` |
| Unit tests | `swift-testing` |
| Purchases, subscriptions, paywall | `storekit` |
| Widgets | `widgetkit` |
| Notifications | `push-notifications` |
| Sign in with Apple, Face ID | `authentication`; stored tokens: `swift-security`; hashing and encryption: `cryptokit` |
| Photos and camera | `photokit`; text or object recognition: `vision-framework`; video playback: `avkit` |
| Speech to text | `speech-recognition` |
| Maps and location | `mapkit` |
| 2D games | `spritekit` |
| Slow builds | `xcode-build-orchestrator` (it calls `xcode-build-benchmark`, `xcode-compilation-analyzer`, `xcode-project-analyzer`, `spm-build-analysis`, `xcode-build-fixer`); apply only what the user approves |
| Crashes, hangs, memory | `debugging-instruments`; leaks: `ios-memgraph-analysis` |
| TestFlight testers and notes | `asc-testflight-orchestration`; their crashes and feedback: `asc-crash-triage` |
| Certificates, new bundle IDs | `asc-signing-setup` |
| Store page text | `asc-metadata-sync`; translations: `asc-localize-metadata`; keywords: `app-store-optimization`; release notes: `asc-whats-new-writer`; screenshots: `app-store-screenshots`, sizes: `asc-screenshot-resize` |
| Prices | `asc-ppp-pricing`; subscription names per country: `asc-subscription-localization` |
| Review submission | `app-store-review` before, `asc-submission-health` when blocked, `asc-release-flow` to submit |
| Downloads and sales numbers | `asc-analytics-reports` |
| Any other App Store Connect command | `asc-cli-usage`; finding an app or build ID: `asc-id-resolver` |

When a loaded skill shows `xcodebuild`, `simctl`, or its own build and upload steps, use the `iosdev` command for that part and keep the rest of its advice.

Another Apple framework (HealthKit, EventKit, ActivityKit, ...): `dpearson2699/swift-ios-skills` has a skill per framework. Offer it, and after a yes: `npx -y skills@latest add dpearson2699/swift-ios-skills -g -s <name> -y --no-telemetry`.

## The user's iPhone

Ask before installing. Say which iPhone, what will be installed, and what to check. When the user already asked for the install ("내 폰에 설치해"), that is the approval.

`iosdev device` finds the Mac the iPhone is connected to. The iPhone must be paired, unlocked, and in Developer Mode. Push, camera, background work, and the StoreKit sandbox are the reasons to use a device; everything else stays on the simulator.

## TestFlight and App Store

"배포" means TestFlight. Submit for App Store review only when the user says "심사" or "출시".

`iosdev testflight` raises the app version (`patch` unless told otherwise) and the build number, archives, picks the matching profile and certificate, uploads, waits for processing, and only then writes the new version into the project. Afterwards, record the release with a git tag and a user-facing changelog entry.

Use `--dry-run` to check signing without uploading. If the project has steps around a release (server config, database, an update notice), find them in its docs and run them as documented.

Review submission is irreversible: state the app, version, build, and release notes, wait for the user's yes, then use `asc publish appstore --submit --confirm`. Definitive API errors (409, 422) fail the step; do not retry them away.

Never print, log, or commit an API key, key ID, or issuer ID. The user runs every login.

## Xcode-only tools

SwiftUI previews, the issue navigator, documentation search, String Catalog tools, and crash reports exist only in Xcode. Register the bridge in the one project that needs it, not user-wide, because it starts Xcode in every session:

```bash
claude mcp add -s project xcode -- xcrun mcpbridge
```

The user allows it once in Xcode: Settings > Intelligence > Model Context Protocol > Allow External Agents to Use Xcode Tools. Never pass `--unsafe-always-allow-all-agents`.
