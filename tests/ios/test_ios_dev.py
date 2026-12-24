import json
import os
import re
import subprocess
import tempfile
import time
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
PLUGIN_ROOT = REPO_ROOT / "plugins" / "ios"
SKILL_ROOT = PLUGIN_ROOT / "skills" / "ios-dev"
IOSDEV = SKILL_ROOT / "scripts" / "iosdev"

# 마지막 인자가 원격 명령, 그 앞이 호스트다. 점검 요청에는 준비된 값을, 나머지에는 정해 둔 종료 코드를 돌려준다.
FAKE_SSH = """#!/bin/bash
cmd=${@: -1}; host=${@: -2:1}
case $cmd in
  *__probe*) cat "$FAKE/$host.probe" ;;
  *__clean_old*) echo "$host ${cmd##*-- }" >>"$FAKE/cleaned" ;;
  *__setup*) [ -f "$FAKE/$host.probe" ] || exit 255; echo "$host" >>"$FAKE/prepared"; exit "$(cat "$FAKE/rc")" ;;
  *bin/iosdev*) echo "$host $cmd" >>"$FAKE/calls"; exit "$(cat "$FAKE/rc")" ;;
esac
"""


class IosdevFromAnotherPcTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.fake = self.home / "fake"
        self.app = self.home / "MyApp"
        bin_dir = self.home / "bin"
        for d in (self.fake, self.app, bin_dir, self.home / ".config/iosdev"):
            d.mkdir(parents=True)
        for name, body in {
            "ssh": FAKE_SSH,
            "rsync": '#!/bin/bash\necho "$*" >>"$FAKE/rsync"\n',
            "uname": "#!/bin/bash\necho Linux\n",
            "npx": '#!/bin/bash\necho "$*" >>"$FAKE/npx"\n',
        }.items():
            (bin_dir / name).write_text(body)
            (bin_dir / name).chmod(0o755)
        (self.home / ".config/iosdev/config").write_text('MACS="busy idle off"\n')
        (self.app / "project.yml").write_text('settings:\n  MARKETING_VERSION: "1.2.9"\n')
        self.set_mac("busy", 400)
        self.set_mac("idle", 30)
        (self.fake / "rc").write_text("0")
        self.env = {
            "HOME": str(self.home),
            "FAKE": str(self.fake),
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "LANG": "C.UTF-8",
        }

    def set_mac(self, name, load, free=50, phone=""):
        (self.fake / f"{name}.probe").write_text(f"{load}\t{free}\t{phone}\n")

    def iosdev(self, *args, **env):
        return subprocess.run(
            [str(IOSDEV), *args], cwd=self.app, env=self.env | env, capture_output=True, text=True
        )

    def used_macs(self):
        return [line.split()[0] for line in (self.fake / "calls").read_text().splitlines()]

    def test_picks_the_least_busy_mac_that_is_on(self):
        result = self.iosdev("build")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(["idle"], self.used_macs())
        self.assertIn("off: 연결 안 됨", result.stderr)

    def test_old_builds_are_looked_up_on_every_mac(self):
        self.assertEqual(0, self.iosdev("clean", "--old", "--yes").returncode)
        cleaned = sorted((self.fake / "cleaned").read_text().splitlines())
        self.assertEqual([f"{mac} __clean_old --yes" for mac in ("busy", "idle", "off")], cleaned)
        self.assertNotEqual(0, self.iosdev("clean", "--old", "--yse").returncode)

    def test_keeps_the_last_mac_until_it_gets_busy(self):
        self.iosdev("build")
        self.set_mac("busy", 5)
        self.set_mac("idle", 140)
        self.iosdev("build")
        self.set_mac("idle", 160)
        self.iosdev("build")
        self.assertEqual(["idle", "idle", "busy"], self.used_macs())

    def test_skips_a_mac_with_a_full_disk(self):
        self.set_mac("idle", 30, free=9)
        self.iosdev("build")
        self.assertEqual(["busy"], self.used_macs())

    def test_device_goes_to_the_mac_with_the_iphone(self):
        self.assertNotEqual(0, self.iosdev("device").returncode)
        self.set_mac("busy", 400, phone="My iPhone")
        self.assertEqual(0, self.iosdev("device").returncode)
        self.assertEqual(["busy"], self.used_macs())

    def test_never_sends_secrets_or_generated_projects(self):
        self.iosdev("build")
        sent = next(line for line in (self.fake / "rsync").read_text().splitlines() if "--delete" in line)
        for pattern in (".git", ".env*", "*.p8", "*.p12", "*.xcodeproj"):
            self.assertIn(f"--exclude {pattern} ", sent)

    def test_leaves_out_folders_git_ignores_unless_asked(self):
        subprocess.run(["git", "init", "-q", "."], cwd=self.app, check=True)
        (self.app / ".gitignore").write_text("backups/\nvendor/\nLocal.plist\n")
        for name in ("backups", "vendor"):
            (self.app / name).mkdir()
            (self.app / name / "x").write_text("x")
        (self.app / "Local.plist").write_text("x")
        (self.app / ".iosdev").write_text("SYNC_INCLUDE=vendor\n")
        self.iosdev("build")
        sent = next(line for line in (self.fake / "rsync").read_text().splitlines() if "--delete" in line)
        self.assertIn("--exclude /backups/", sent)
        self.assertNotIn("vendor", sent)
        self.assertNotIn("Local.plist", sent)

    def test_version_is_written_only_after_a_successful_upload(self):
        project = self.app / "project.yml"
        (self.fake / "rc").write_text("1")
        self.assertNotEqual(0, self.iosdev("testflight").returncode)
        self.assertIn('"1.2.9"', project.read_text())
        (self.fake / "rc").write_text("0")
        self.assertEqual(0, self.iosdev("testflight", "--dry-run").returncode)
        self.assertIn('"1.2.9"', project.read_text())
        self.assertEqual(0, self.iosdev("testflight").returncode)
        self.assertIn('"1.2.10"', project.read_text())
        self.assertEqual(0, self.iosdev("testflight", "minor").returncode)
        self.assertIn('"1.3.0"', project.read_text())

    def test_explains_what_is_missing(self):
        (self.home / ".config/iosdev/config").unlink()
        self.assertIn("MACS=", self.iosdev("build").stderr)
        (self.app / "project.yml").unlink()
        self.assertIn("Xcode 프로젝트를 찾지 못했습니다", self.iosdev("build").stderr)


    def test_setup_remembers_the_macs_and_installs_only_missing_skills(self):
        config = self.home / ".config/iosdev/config"
        config.write_text('DEVICE_TYPE="iPhone 17"\nMACS="old"\n')
        (self.home / ".claude/skills/swiftui-pro").mkdir(parents=True)
        result = self.iosdev("setup", "busy", "idle")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual('DEVICE_TYPE="iPhone 17"\nMACS="busy idle"\n', config.read_text())
        self.assertEqual(["busy", "idle"], (self.fake / "prepared").read_text().split())
        installed = (self.fake / "npx").read_text()
        self.assertIn("storekit", installed)
        self.assertNotIn("swiftui-pro", installed)
        self.assertNotIn("codex", installed)

    def test_setup_fails_until_the_user_has_done_their_part(self):
        (self.home / ".claude").mkdir()
        result = self.iosdev("setup", "off")
        self.assertNotEqual(0, result.returncode)
        self.assertIn("ssh off", result.stdout)
        (self.fake / "rc").write_text("1")
        self.assertNotEqual(0, self.iosdev("setup", "idle").returncode)


class IosdevSetupOnMacTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.bin = self.home / "bin"
        self.bin.mkdir()
        (self.home / ".claude").mkdir()
        self.command("uname", "echo Darwin")
        self.command("npx", "exit 0")
        self.command("xcrun", "echo 'iOS 27.0 (27.0)'")

    def command(self, name, body):
        (self.bin / name).write_text(f"#!/bin/bash\n{body}\n")
        (self.bin / name).chmod(0o755)

    def setup_mac(self):
        env = {"HOME": str(self.home), "PATH": f"{self.bin}:/usr/bin:/bin", "LANG": "C.UTF-8"}
        return subprocess.run([str(IOSDEV), "setup"], cwd=self.home, env=env, capture_output=True, text=True)

    def test_bare_mac_lists_what_only_the_user_can_do(self):
        self.command("xcodebuild", "exit 1")
        result = self.setup_mac()
        self.assertNotEqual(0, result.returncode)
        self.assertIn("Xcode 설치", result.stdout)
        self.assertIn("Homebrew 설치", result.stdout)
        self.assertNotIn("준비됨\n  TestFlight", result.stdout)

    def test_installs_missing_tools(self):
        self.command("xcodebuild", "exit 0")
        self.command("brew", f'echo "$*" >>"{self.home}/brew"')
        result = self.setup_mac()
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        self.assertIn("mobai-app/tap/simslim", (self.home / "brew").read_text())
        self.assertIn("빌드와 시뮬레이터: 준비됨", result.stdout)

    def test_downloads_the_simulator_when_there_is_none(self):
        self.command("xcodebuild", f'echo "$*" >>"{self.home}/xcodebuild"')
        self.command("xcrun", "echo '== Runtimes =='")
        self.command("brew", "exit 0")
        self.setup_mac()
        self.assertIn("-downloadPlatform iOS", (self.home / "xcodebuild").read_text())


class IosdevSimulatorTest(unittest.TestCase):
    """이미 있는 시뮬레이터의 SimSlim 설정을 언제 바꾸는지 본다."""

    def slim_calls(self, disabled, exists=True, prepare=None, check=None, fails_with=None):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / "bin").mkdir()
            app = home / "MyApp"
            (app / "MyApp.xcodeproj").mkdir(parents=True)
            devices = [{"name": "MyApp", "udid": "U1"}] if exists else []
            runtime = "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
            (home / "devices").write_text(json.dumps({"devices": {runtime: devices}}))
            (home / "types").write_text(json.dumps({"devicetypes": [{"name": "iPhone 17 Pro"}]}))
            (home / "runtimes").write_text(
                json.dumps({"runtimes": [{"isAvailable": True, "identifier": runtime, "version": "27.0"}]})
            )
            for name, body in {
                "uname": "echo Darwin",
                "lockf": 'while [ "${1#-}" != "$1" ]; do [ "$1" != -t ] || shift; shift; done; shift; exec "$@"',
                "xcodebuild": """echo '{"project":{"schemes":["MyApp"]}}'""",
                "xcrun": 'case "$*" in *"list devices "*) cat "$HOME/devices" ;; *devicetypes*) cat "$HOME/types" ;;'
                ' *runtimes*) cat "$HOME/runtimes" ;; *create*) echo U2 ;; esac',
                "simslim": 'echo "$*" >>"$HOME/slim"; case $1 in verify) exit 1 ;;'
                f""" status) echo '{{"managedDisabled": {disabled}}}' ;; esac""",
                "npx": "exit 0",
                "mobilebuildmcp": "exit 0",
            }.items():
                (home / "bin" / name).write_text(f"#!/bin/bash\n{body}\n")
                (home / "bin" / name).chmod(0o755)
            if prepare:
                prepare(home)
            env = {"HOME": str(home), "PATH": f"{home}/bin:{os.environ['PATH']}", "LANG": "C.UTF-8"}
            result = subprocess.run([str(IOSDEV), "build"], cwd=app, env=env, capture_output=True, text=True)
            if fails_with:
                self.assertNotEqual(0, result.returncode)
                self.assertIn(fails_with, result.stderr)
                return []
            self.assertEqual(0, result.returncode, result.stdout + result.stderr)
            if check:
                check(home)
            return [line for line in (home / "slim").read_text().splitlines() if line.startswith("on ")]

    def test_leaves_a_simulator_someone_already_slimmed(self):
        self.assertEqual([], self.slim_calls(disabled=111))

    def test_slims_a_stock_simulator(self):
        self.assertEqual(["on U1"], self.slim_calls(disabled=0))

    def test_slims_a_new_simulator(self):
        self.assertEqual(["on U2"], self.slim_calls(disabled=0, exists=False))

    def test_does_not_create_a_simulator_the_user_named(self):
        def prepare(home):
            (home / "MyApp/.iosdev").write_text("SIMULATOR=Shared\n")

        self.slim_calls(disabled=0, prepare=prepare, fails_with="'Shared' 시뮬레이터가 이 Mac 에 없습니다")

    def test_a_build_removes_other_apps_unused_builds(self):
        def prepare(home):
            for name, days in (("Old-1", 20), ("New-2", 2)):
                work = home / ".iosdev/work" / name
                for folder in (work / "DerivedData", work / "artifacts", home / ".iosdev/src" / name):
                    folder.mkdir(parents=True)
                then = time.time() - days * 86400
                os.utime(work, (then, then))

        def check(home):
            base = home / ".iosdev"
            left = sorted(str(p.relative_to(base)) for name in ("Old-1", "New-2") for p in base.glob(f"*/{name}"))
            self.assertEqual(["src/New-2", "work/New-2", "work/Old-1"], left)
            self.assertEqual(["artifacts"], [p.name for p in (home / ".iosdev/work/Old-1").iterdir()])
            self.assertTrue((home / ".iosdev/work/New-2/DerivedData").exists())

        self.slim_calls(disabled=1, prepare=prepare, check=check)


class IosdevOldBuildsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        (self.home / "bin").mkdir()
        for name, body in {
            "uname": "echo Darwin",
            # 시험용 info.plist 는 "키=값" 줄로 적는다.
            "plutil": 'sed -n "s/^$2=//p" "${@: -1}" | grep .',
        }.items():
            (self.home / "bin" / name).write_text(f"#!/bin/bash\n{body}\n")
            (self.home / "bin" / name).chmod(0o755)
        self.source = self.home / "App.xcodeproj"
        self.source.mkdir()

    def build(self, path, days, *extra, source=None):
        folder = self.home / path
        (folder / "Build").mkdir(parents=True)
        used = datetime.now(timezone.utc) - timedelta(days=days)
        (folder / "info.plist").write_text(
            f"LastAccessedDate={used:%Y-%m-%dT%H:%M:%SZ}\nWorkspacePath={source or self.source}\n"
        )
        for name in extra:
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            (folder / name).write_text("x")
        return folder

    def clean_old(self, *args):
        env = {"HOME": str(self.home), "PATH": f"{self.home}/bin:/usr/bin:/bin", "LANG": "C.UTF-8"}
        result = subprocess.run(
            [str(IOSDEV), "clean", "--old", *args], cwd=self.home, env=env, capture_output=True, text=True
        )
        self.assertEqual(0, result.returncode, result.stderr)
        return result.stdout

    def test_only_shows_until_told_to_delete(self):
        old = self.build("Project/a/build", 20)
        recent = self.build("Project/b/build", 3)
        with (old / "Build/big").open("wb") as big:
            big.write(os.urandom(1024) * 110_000)
        self.build("Project/c/build", 20)
        listed = self.clean_old()
        self.assertIn(str(old), listed)
        self.assertIn("100MB 미만 폴더 1개", listed)
        self.assertNotIn(str(recent), listed)
        self.assertTrue(old.exists())
        self.clean_old("--yes")
        self.assertFalse(old.exists())
        self.assertTrue(recent.exists())

    def test_deletes_only_what_was_shown(self):
        old = self.build("Project/a/build", 20)
        self.assertIn("먼저 실행하세요", self.clean_old("--yes"))
        self.assertTrue(old.exists())
        self.clean_old()
        later = self.build("Project/b/build", 20)
        self.clean_old("--yes")
        self.assertEqual([False, True], [old.exists(), later.exists()])

    def test_never_deletes_a_folder_that_holds_anything_else(self):
        kept = [
            self.build("Project/a/build", 90, "review.mp4"),
            self.build("Project/b/build", 90, "Build/App.ipa"),
            self.build("Project/c/build", 90, "TestFlight/1/App.xcarchive/Info.plist"),
        ]
        nested = self.build("Project/a/build/phone", 1)
        self.clean_old()
        self.clean_old("--yes")
        self.assertEqual([True] * 4, [folder.exists() for folder in (*kept, nested)])

    def test_finds_default_folder_of_a_deleted_project(self):
        orphan = self.build("Library/Developer/Xcode/DerivedData/App-abc", 1, source=self.home / "gone.xcodeproj")
        self.clean_old()
        self.clean_old("--yes")
        self.assertFalse(orphan.exists())


class IosPluginTest(unittest.TestCase):
    def test_setup_installs_exactly_the_skills_the_guide_points_to(self):
        skill = (SKILL_ROOT / "SKILL.md").read_text(encoding="utf-8")
        table = skill.split("## Which skill to load for what")[1].split("When a loaded skill")[0]
        guide = set(re.findall(r"`([a-z0-9]+(?:-[a-z0-9]+)*)`", table)) - {"iosdev"}
        lines = (SKILL_ROOT / "scripts" / "skills.txt").read_text().splitlines()
        self.assertEqual({name for line in lines for name in line.split()[1:]}, guide)

    def test_skill_links_resolve(self):
        skill = (SKILL_ROOT / "SKILL.md").read_text(encoding="utf-8")
        self.assertIn("name: ios-dev", skill)
        self.assertIn("references/setup.md", skill)
        self.assertTrue((SKILL_ROOT / "references" / "setup.md").is_file())
        self.assertTrue(os.access(IOSDEV, os.X_OK))

    def test_codex_adapter_points_to_canonical_skill(self):
        adapter = PLUGIN_ROOT / "codex" / "ios-dev"
        self.assertTrue(adapter.is_symlink())
        self.assertEqual(SKILL_ROOT, Path(os.path.realpath(adapter)))

    def test_plugin_is_registered_in_marketplace(self):
        marketplace = json.loads((REPO_ROOT / ".claude-plugin" / "marketplace.json").read_text(encoding="utf-8"))
        entry = next(p for p in marketplace["plugins"] if p["name"] == "ios")
        self.assertEqual("./plugins/ios", entry["source"])


if __name__ == "__main__":
    unittest.main()
