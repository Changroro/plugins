"""system-checkup 의 정리 후보가 지우면 안 되는 것을 내놓지 않는지 확인한다."""
import os
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))),
                       "plugins", "system-checkup", "skills", "system-checkup", "scripts")
GB = 1024 ** 3


class StorageCandidatesTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = os.path.join(self.tmp.name, "home")
        self.work = os.path.join(self.tmp.name, "work")
        os.makedirs(self.work)
        # 이 PC 의 실제 시뮬레이터·로그가 결과에 섞이지 않게 막는다.
        self.bin = os.path.join(self.tmp.name, "bin")
        os.makedirs(self.bin)
        for name in ("xcrun", "journalctl", "apt-get", "crontab"):
            self.stub(name, "exit 1")
        self.sizes = []

    def stub(self, name, body):
        path = os.path.join(self.bin, name)
        with open(path, "w") as f:
            f.write(f"#!/bin/sh\n{body}\n")
        os.chmod(path, 0o755)

    def add(self, rel, *files, age_days=0):
        path = os.path.join(self.home, rel)
        os.makedirs(path, exist_ok=True)
        for name in files:
            full = os.path.join(self.home, name)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            open(full, "w").close()
        if age_days:
            subprocess.run(["perl", "-e", "my $t = time - 86400 * shift; utime $t, $t, @ARGV",
                            str(age_days), path], check=True)
        self.sizes.append((path, GB))
        return path

    def run_candidates(self):
        with open(os.path.join(self.work, "home"), "w") as f:
            f.writelines(f"{size}\t{path}\n" for path, size in self.sizes)
        script = (f'set -uo pipefail; WORK={self.work}; DU_FILE=$WORK/home; : >$WORK/cand; HERE={SCRIPTS}; WITH_DU=1; DOCKER_OK=0; '
                  'CMD_TIMEOUT=1; . $HERE/lib.sh; collect_usage; . $HERE/modules/storage_candidates.sh; cat $WORK/cand')
        env = {**os.environ, "HOME": self.home, "LC_ALL": "C",
               "PATH": self.bin + os.pathsep + os.environ["PATH"]}
        done = subprocess.run(["bash", "-c", script], env=env, capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertNotIn(SCRIPTS, done.stderr)
        return done.stdout

    def grade_of(self, out, path):
        return [line.split("\t")[0] for line in out.splitlines()
                if "\t" in line and path in line.split("\t")[2]]

    def test_conversation_logs_and_memory_are_never_offered(self):
        self.add(".claude/projects/p/memory", ".claude/projects/p/a.jsonl", age_days=400)
        self.add(".claude/projects", age_days=400)
        self.add(".codex/sessions", ".codex/sessions/b.jsonl", age_days=400)
        out = self.run_candidates()
        self.assertNotIn(".claude/projects", out)
        self.assertNotIn(".codex/sessions", out)

    def test_installed_tools_are_not_build_folders(self):
        self.add(".nvm/lib/node_modules")
        self.add("Applications/Pen.app/Contents/node_modules")
        out = self.run_candidates()
        self.assertNotIn("node_modules", out)

    def test_build_folder_grades(self):
        npm = self.add("p/web/node_modules", "p/web/package.json", age_days=30)
        unknown = self.add("p/app/build")
        shipped = self.add("p/ios/DerivedData", "p/ios/DerivedData/out/App.ipa")
        nested = self.add("p/ios/DerivedData/out/build")
        out = self.run_candidates()
        self.assertEqual(self.grade_of(out, npm), ["2"])
        self.assertEqual(self.grade_of(out, unknown), ["3"])
        self.assertEqual(self.grade_of(out, shipped), ["3"])
        self.assertEqual(self.grade_of(out, nested), [])
        self.assertRegex(out, r"묶음 — 2주 넘게 안 건드린 빌드 폴더 1\.0GB: \d+\n")

    def test_environment_used_by_scheduled_job_is_held_back(self):
        used = self.add("p/bot/.venv", "p/bot/pyproject.toml", age_days=90)
        similar = self.add("p/bot-old/.venv", "p/bot-old/pyproject.toml", age_days=90)
        self.stub("crontab", f"echo '*/30 * * * * cd {self.home}/p/bot && .venv/bin/tick'")
        out = self.run_candidates()
        self.assertEqual(self.grade_of(out, used), ["9"])
        self.assertEqual(self.grade_of(out, similar), ["2"])

    def test_backup_and_unknown_caches_need_checking(self):
        self.add(".cache/deja-dup")
        self.add(".cache/my-archive")
        self.add(".cache/huggingface")
        out = self.run_candidates()
        self.assertEqual(self.grade_of(out, "~/.cache/deja-dup"), ["3"])
        self.assertEqual(self.grade_of(out, "~/.cache/my-archive"), ["3"])
        self.assertEqual(self.grade_of(out, "~/.cache/huggingface"), ["2"])

    @unittest.skipUnless(sys.platform == "darwin", "macOS 전용 경로")
    def test_sandboxed_app_cache_is_offered_without_app_data(self):
        cache = self.add("Library/Containers/com.apple.CoreDevice.CoreDeviceService/Data/Library/Caches")
        self.add("Library/Containers/com.example.notes/Data/Documents")
        out = self.run_candidates()
        self.assertIn(f"find {cache} -mindepth 1 -delete", out)
        self.assertNotIn("com.example.notes", out)

    def test_held_files_are_summed_per_process_once_per_file(self):
        row = "Xcode\\\\x20Service 42 me {fd}w REG 1,15 314572800 0 {ino} /tmp/a log.txt"
        rows = [row.format(fd=1, ino=7), row.format(fd=2, ino=7), row.format(fd=3, ino=8)]
        self.stub("lsof", "cat <<'EOF'\nCOMMAND PID USER FD TYPE DEVICE SIZE/OFF NLINK NODE NAME\n"
                  + "\n".join(rows).replace("\\\\", "\\") + "\nEOF")
        done = subprocess.run(["bash", "-c", f"set -u; export LC_ALL=C; WORK={self.work}; . {SCRIPTS}/lib.sh; held_files; held_files"],
                              env={**os.environ, "PATH": self.bin + os.pathsep + os.environ["PATH"]},
                              capture_output=True, text=True)
        self.assertEqual(done.stdout.count("600.0MB  Xcode Service(42)  파일 2개"), 1, done.stdout + done.stderr)

    def test_worktree_changed_today_is_held_back(self):
        tree = self.add("p/.claude/worktrees/agent-1", "p/.claude/worktrees/agent-1/.git")
        out = self.run_candidates()
        self.assertEqual(self.grade_of(out, tree), ["9"])


if __name__ == "__main__":
    unittest.main()
