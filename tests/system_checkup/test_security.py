"""SSH 설정 해석과 포트 목록이 실제보다 안전하게(또는 위험하게) 보고하지 않는지 확인한다."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[2] / "plugins/system-checkup/skills/system-checkup/scripts"


class SecurityTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        (self.tmp / "sshd_config.d").mkdir()

    def value(self, main, key, default, **dropins):
        (self.tmp / "sshd_config").write_text(main)
        for name, text in dropins.items():
            (self.tmp / "sshd_config.d" / f"{name}.conf").write_text(text)
        script = (f'WORK={self.tmp}; CMD_TIMEOUT=5; . {SCRIPTS}/lib.sh; '
                  f'SSH_CONF=$(sshd_lines {self.tmp}/sshd_config); sshd_value {key} {default}')
        done = subprocess.run(["bash", "-uc", script], capture_output=True, text=True)
        self.assertEqual(done.stderr, "")
        return done.stdout.strip()

    def test_first_value_wins_including_dropins(self):
        main = "Include sshd_config.d/*.conf\nPasswordAuthentication no\n"
        self.assertEqual(self.value(main, "passwordauthentication", "yes", a="PasswordAuthentication yes\n"), "yes")

    def test_match_block_and_comments_do_not_count(self):
        main = "#PermitRootLogin no\nMatch User bot\n  PermitRootLogin yes\n"
        self.assertEqual(self.value(main, "permitrootlogin", "prohibit-password"), "prohibit-password")

    def test_old_name_and_equals_form(self):
        self.assertEqual(self.value("ChallengeResponseAuthentication=no\n", "kbdinteractiveauthentication", "yes"), "no")

    @unittest.skipIf(os.geteuid() == 0, "root 는 모든 파일을 읽는다")
    def test_unreadable_dropin_is_unknown_not_default(self):
        dropin = self.tmp / "sshd_config.d" / "a.conf"
        dropin.write_text("")
        dropin.chmod(0)
        main = "Port 2222\nInclude sshd_config.d/*.conf\nPasswordAuthentication no\n"
        self.assertEqual(self.value(main, "passwordauthentication", "yes"), "?")
        self.assertEqual(self.value(main, "port", "22"), "2222")

    def test_same_port_on_two_addresses_is_listed_twice(self):
        stub = self.tmp / "ss"
        stub.write_text("#!/bin/sh\ncat <<'EOF'\n"
                        "LISTEN 0 1 100.64.0.1:8080 0.0.0.0:*\nLISTEN 0 1 0.0.0.0:8080 0.0.0.0:*\n"
                        "LISTEN 0 1 [::]:8080 [::]:*\nLISTEN 0 1 127.0.0.1:9 0.0.0.0:*\nEOF\n")
        stub.chmod(0o755)
        out = subprocess.run(["bash", str(SCRIPTS / "collect.sh"), "security", "--no-docker"], capture_output=True, text=True,
                             env={**os.environ, "PATH": f"{self.tmp}:{os.environ['PATH']}"}).stdout
        self.assertIn("1개 포트", out)
        self.assertRegex(out, r"8080 +100\.64\.0\.1")
        self.assertRegex(out, r"8080 +모든 네트워크")


if __name__ == "__main__":
    unittest.main()
