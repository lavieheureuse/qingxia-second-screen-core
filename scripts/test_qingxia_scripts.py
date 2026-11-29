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

    def test_toggle_script_runs_from_protected_programdata_copy(self):
        text = read("install-driver.ps1")
        self.assertIn("GetFolderPath('CommonApplicationData')", text)
        self.assertIn("$DataScripts     = Join-Path $DataDir 'scripts'", text)
        self.assertIn("$script:ScriptsDir = $DataScripts", text)
        # Helpers (including the SYSTEM-task toggle script) run from the copy, never from CoreDir.
        self.assertIn("Join-Path $ScriptsDir $Name", text)
        self.assertNotRegex(text, r"Join-Path \$CoreDir '[^']*\.ps1'")
        self.assertIn("Copy-Item", text)

    def test_programdata_acl_is_protected(self):
        text = read("install-driver.ps1")
        self.assertIn("SetAccessRuleProtection($true, $false)", text)
        self.assertIn("SetOwner($admins)", text)
        self.assertIn("'ReadAndExecute'", text)
        self.assertIn("S-1-5-32-545", text)
        self.assertIn("S-1-5-18", text)
        self.assertIn("ReparsePoint", text)

    def test_marker_lives_under_programdata_and_is_passed_on(self):
        marker_line = r"\$Marker\s*= Join-Path \$DataDir 'driver[\\]installed-by-eternalmonitor\.txt'"
        install = read("install-driver.ps1")
        self.assertRegex(install, marker_line)
        self.assertIn("'-Marker', $Marker", install)
        uninstall = read("uninstall-driver.ps1")
        self.assertIn("CommonApplicationData", uninstall)
        self.assertRegex(uninstall, marker_line)
        self.assertIn("-Marker $Marker", uninstall)
        self.assertIn("Remove-Item -LiteralPath $DataDir", uninstall)
        for name in ("vdd-driver-remove.ps1", "vdd-driver-repair.ps1"):
            script = (UPSTREAM_SCRIPTS / name).read_text(encoding="utf-8-sig")
            self.assertRegex(script, r"(?i)param\(\[string\]\$Marker\)", name)
            self.assertIn(r"'..\driver\installed-by-eternalmonitor.txt'", script, name)

    def test_install_cleans_up_in_finally(self):
        text = read("install-driver.ps1")
        self.assertIn("finally", text)
        tail = text[text.index("finally"):]
        self.assertIn("vdd-toggle.ps1' @('-Action', 'disable')", tail)
        self.assertIn("display-guard.ps1' @('-Action', 'check'", tail)
        self.assertIn("Write-Result", tail)
        self.assertNotIn("Stop-Install", text)

    def test_marker_written_before_driver_verify(self):
        text = read("install-driver.ps1")
        write = text.index("WriteAllText($Marker, $uninstaller")
        self.assertLess(write, text.index("Test-VddDriver", write))


if __name__ == "__main__":
    unittest.main()
