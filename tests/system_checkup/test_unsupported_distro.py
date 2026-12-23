"""apt·dpkg 가 없는 Linux 에서 못 잰 항목이 조용히 빠지지 않는지 확인한다."""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

COLLECT = Path(__file__).resolve().parents[2] / "plugins/system-checkup/skills/system-checkup/scripts/collect.sh"
TOOLS = ("bash awk cat chmod cut date dirname find grep head id ls mkdir mktemp paste perl ps rm sed sort "
         "tail timeout tr uniq uptime wc").split()


class UnsupportedDistroTest(unittest.TestCase):
    def test_missing_package_manager_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name in TOOLS:
                if path := shutil.which(name):
                    os.symlink(path, os.path.join(tmp, name))
            uname = os.path.join(tmp, "uname")
            Path(uname).write_text("#!/bin/sh\necho Linux\n")
            os.chmod(uname, 0o755)
            done = subprocess.run([shutil.which("bash"), str(COLLECT), "health", "residue"],
                                  env={"PATH": tmp, "HOME": tmp}, capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("[측정불가: 시스템 업데이트", done.stdout)
        self.assertIn("[측정불가: 시스템 패키지", done.stdout)
        self.assertIn("[측정불가: 시스템 로그(journal)를 읽을 수 없음", done.stdout)
        self.assertNotIn("command not found", done.stderr)


if __name__ == "__main__":
    unittest.main()
