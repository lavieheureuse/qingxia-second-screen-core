"""Static checks for the Qingxia driver install/uninstall scripts."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
QINGXIA = ROOT / "installer" / "qingxia"
UPSTREAM_SCRIPTS = ROOT / "installer" / "scripts"
OWN = {"install-driver.ps1", "uninstall-driver.ps1"}


def read(name):
    return (QINGXIA / name).read_text(encoding="utf-8-sig")


class QingxiaScripts(unittest.TestCase):
    def test_both_scripts_declare_params(self):
        for name in OWN:
            text = read(name)
            self.assertRegex(text, r"(?i)param\(", name)
            self.assertIn("$CoreDir", text, name)
            self.assertIn("$ResultFile", text, name)

    def test_install_uses_qingxia_names(self):
        text = read("install-driver.ps1")
        self.assertIn("Qingxia SecondScreen VDD", text)
        self.assertIn("Qingxia SecondScreen Host UDP", text)
        self.assertIn("qx-host.exe", text)
        self.assertIn("vdd-setup-x64.exe", text)
        self.assertNotIn("EternalMonitor VDD", text)
        self.assertNotIn("EternalMonitor Host", text)

    def test_uninstall_uses_qingxia_names(self):
        text = read("uninstall-driver.ps1")
        self.assertIn("Qingxia SecondScreen VDD", text)
        self.assertIn("Qingxia SecondScreen Host UDP", text)
        self.assertNotIn("EternalMonitor VDD", text)
        self.assertNotIn("EternalMonitor Host", text)

    def test_called_scripts_exist(self):
        for name in OWN:
            called = set(re.findall(r"[\w-]+\.ps1", read(name))) - OWN
            self.assertTrue(called, name)
            for script in called:
                self.assertTrue((UPSTREAM_SCRIPTS / script).is_file(), f"{name} calls missing {script}")

    def test_ownership_marker_matches_upstream_remove_script(self):
        marker = "installed-by-eternalmonitor.txt"
        self.assertIn(marker, read("install-driver.ps1"))
        self.assertIn(marker, (UPSTREAM_SCRIPTS / "vdd-driver-remove.ps1").read_text(encoding="utf-8-sig"))

    def test_tasks_remove_accepts_prefix(self):
        text = (UPSTREAM_SCRIPTS / "vdd-tasks-remove.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("$TaskNamePrefix", text)


if __name__ == "__main__":
    unittest.main()
