import tempfile, unittest
from pathlib import Path
from types import SimpleNamespace as NS
import firefly as f

class FakeTV:
    def __init__(self, refuse=()):
        self.installed = set(f.BLOAT) | set(f.ALEXA) | f.PROTECTED | {"org.videolan.vlc"}
        self.off, self.refuse, self.settings, self.log = set(), set(refuse), {}, []
    def packages(self, flag=""):
        return set(self.off if flag == "-d" else self.installed)
    def shell(self, cmd):
        self.log.append(cmd); w = cmd.split()
        if cmd.startswith("pm disable-user") and w[-1] not in self.refuse: self.off.add(w[-1])
        if cmd.startswith("pm enable"): self.off.discard(w[-1])
        if cmd.startswith("settings put"): self.settings[w[3]] = w[4]
        if cmd.startswith("settings delete"): self.settings.pop(w[3], None)
        if cmd.startswith("settings get"): return self.settings.get(w[3], "null")
        if "meminfo" in cmd:
            return "MemTotal: 9 kB\nMemAvailable: 9 kB\nSwapTotal: 9 kB\nSwapFree: 9 kB"
        return ""

def opts(**k): return NS(**{"alexa": False, "app": [], "apply": True, **k})

class Tests(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory(); self.addCleanup(d.cleanup)
        old = f.STATE; f.STATE = Path(d.name) / "s.json"
        self.addCleanup(setattr, f, "STATE", old)
    def test_lists_never_touch_protected(self):
        self.assertFalse(f.PROTECTED & (set(f.BLOAT) | set(f.ALEXA)))
    def test_preview_changes_nothing(self):
        tv = FakeTV(); s = f.load()
        f.clean(tv, s, opts(apply=False)); f.speed(tv, s, opts(apply=False))
        self.assertEqual((tv.off, tv.log), (set(), []))
    def test_optional_groups_need_flags(self):
        tv = FakeTV(); f.clean(tv, f.load(), opts())
        self.assertEqual(tv.off, set(f.BLOAT))
    def test_app_turns_off_only_installed_unprotected_packages(self):
        tv = FakeTV()
        f.clean(tv, f.load(), opts(app=["org.videolan.vlc", "com.amazon.tv.launcher", "x; reboot"]))
        self.assertEqual(tv.off, set(f.BLOAT) | {"org.videolan.vlc"})
    def test_refused_is_not_recorded(self):
        tv = FakeTV(refuse=["com.amazon.tahoe"]); f.clean(tv, f.load(), opts())
        self.assertNotIn("com.amazon.tahoe", f.load()["disabled"])
    def test_undo_restores_exactly_and_keeps_user_disabled(self):
        tv = FakeTV(); tv.off = {"com.amazon.cloud9"}
        tv.settings = {"window_animation_scale": "1.5"}
        f.clean(tv, f.load(), opts(alexa=True, app=["org.videolan.vlc"]))
        f.speed(tv, f.load(), opts()); f.speed(tv, f.load(), opts())
        f.undo(tv, f.load(), opts())
        self.assertEqual(tv.off, {"com.amazon.cloud9"})
        self.assertEqual(tv.settings, {"window_animation_scale": "1.5"})

if __name__ == "__main__": unittest.main()
