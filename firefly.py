#!/usr/bin/env python3
"""firefly - make a Fire TV faster over ADB, with undo.

  scan                     find the TV, show memory/storage (changes nothing)
  clean [--alexa] [--app PACKAGE] [--apply]   turn off bloat (preview unless --apply)
  speed [--apply]          animations off, clear app caches, free memory
  undo                     restore every app and setting firefly changed
"""
import argparse, json, re, shutil, socket, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

STATE = Path(__file__).with_name("firefly-state.json")

# Never turned off, whatever the lists below say.
PROTECTED = {
    "com.amazon.firebat", "com.amazon.avod",  # Prime Video (firebat is its TV app)
    "com.netflix.ninja", "com.disney.disneyplus", "com.hbo.hbonow",
    "com.amazon.firetv.youtube", "com.crunchyroll.crunchyroid",
    "com.amazon.tv.launcher", "com.amazon.tv.ime", "com.amazon.tv.settings.v2",
    "com.amazon.tv.livetv", "com.amazon.venezia", "com.amazon.device.software.ota",
}

BLOAT = {
    "com.amazon.client.metrics": "usage tracking",
    "com.amazon.device.metrics": "usage tracking",
    "com.amazon.tv.fw.metrics": "usage tracking",
    "com.amazon.wirelessmetrics.service": "Wi-Fi usage tracking",
    "com.amazon.perfcollection": "performance data collection",
    "com.amazon.device.logmanager": "log uploads",
    "com.amazon.dp.logger": "log collection",
    "com.amazon.device.crashmanager": "crash report uploads",
    "com.amazon.hybridadidservice": "advertising ID",
    "com.amazon.ftvads.deeplinking": "ad links",
    "com.amazon.device.sale.service": "device sale offers",
    "com.amazon.sneakpeek": "content promos",
    "com.amazon.shoptv.client": "Amazon shopping",
    "com.amazon.shoptv.firetv.client": "Amazon shopping",
    "com.amazon.gamehub": "Amazon games",
    "com.amazon.minitv.android.app": "Amazon miniTV",
    "com.amazon.imdb.tv.android.app": "Freevee / IMDb TV",
    "com.imdb.livingroom.firetv": "IMDb",
    "com.amazon.tahoe": "Amazon Kids",
    "com.amazon.cloud9": "Silk web browser",
    "com.amazon.bueller.photos": "Amazon Photos",
    "com.amazon.bueller.music": "Amazon Music",
    "com.amazon.storm.lightning.tutorial": "tutorial",
    "com.amazon.tmm.tutorial": "tutorial",
    "com.amazon.tv.releasenotes": "release notes",
    "com.amazon.ods.kindleconnect": "Kindle support",
    "com.android.printspooler": "printing",
    "com.android.dreams.basic": "extra Android screensaver",
}
ALEXA = {
    "com.amazon.vizzini": "Alexa voice (remote mic button stops working)",
    "com.amazon.alexamediaplayer.runtime.ftv": "Alexa media player",
    "com.amazon.alexa.externalmediaplayer.fireos": "Alexa media player",
    "com.amazon.tv.alexaalerts": "Alexa alarms and timers",
    "com.amazon.tv.alexanotifications": "Alexa notifications",
}
ANIMATIONS = ("window_animation_scale", "transition_animation_scale",
              "animator_duration_scale")
ANIMATION_SPEED = "0"  # 0 is off, 1 is normal


def die(msg):
    sys.exit(f"error: {msg}")


class TV:
    def __init__(self, address):
        self.address = address
        self.adb = shutil.which("adb") or die("adb is not installed")

    def _run(self, *args):
        try:
            r = subprocess.run([self.adb, *args], capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            die("the TV stopped responding")
        return r.returncode, (r.stdout + r.stderr).strip()

    def connect(self):
        self._run("connect", self.address)
        code, out = self._run("-s", self.address, "get-state")
        if code or out != "device":
            die(f"cannot use {self.address} ({out}). Check ADB Debugging and accept the prompt on the TV.")

    def shell(self, cmd):
        code, out = self._run("-s", self.address, "shell", cmd)
        # Without this, a dropped connection would look like an empty answer.
        if code and re.search(r"device .*(not found|offline|unauthorized)|no devices", out):
            die(f"lost connection to the TV: {out}")
        return out

    def packages(self, flag=""):
        return {l[8:].strip() for l in self.shell(f"pm list packages {flag}").splitlines()
                if l.startswith("package:")}


def load():
    if STATE.exists():
        return json.loads(STATE.read_text())
    return {"tv": None, "disabled": [], "settings": {}}


def save(state):
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2) + "\n")
    tmp.replace(STATE)


def discover():
    """Addresses on this /24 that accept ADB connections."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("192.0.2.1", 9))  # sends nothing; only picks the local address
        me = s.getsockname()[0]
    base = me.rsplit(".", 1)[0]

    def probe(ip):
        try:
            socket.create_connection((ip, 5555), 1.5).close()
            return ip
        except OSError:
            return None
    ips = [f"{base}.{n}" for n in range(1, 255) if f"{base}.{n}" != me]
    with ThreadPoolExecutor(64) as pool:
        return [ip for ip in pool.map(probe, ips) if ip]


def memory(tv):
    kb = {k: int(v) for k, v in re.findall(r"(\w+):\s+(\d+) kB", tv.shell("cat /proc/meminfo"))}
    return {"available": kb["MemAvailable"] // 1024, "total": kb["MemTotal"] // 1024,
            "swap": (kb["SwapTotal"] - kb["SwapFree"]) // 1024}


def show_memory(tv, label="Memory"):
    m = memory(tv)
    print(f"{label}: {m['available']} MB available of {m['total']} MB, {m['swap']} MB swapped out")


def scan(tv, state, args):
    print(f"{tv.shell('getprop ro.product.model')} at {tv.address}, "
          f"{tv.shell('getprop ro.build.version.name')}")
    show_memory(tv)
    print("Storage:", " ".join(tv.shell("df -h /data").splitlines()[-1].split()[1:5]),
          "(size used free %)")
    print("Biggest memory users:")
    procs = tv.shell("dumpsys meminfo").partition("Total PSS by process:")[2]
    for line in procs.partition("Total PSS by OOM")[0].strip().splitlines()[:10]:
        print("  ", line.strip())
    print(f"Turned off by firefly: {len(state['disabled'])}")


def clean(tv, state, args):
    wanted = dict(BLOAT)
    if args.alexa:
        wanted.update(ALEXA)
    wanted.update({p: "chosen with --app" for p in args.app})
    off = tv.packages("-d")
    todo = [p for p in wanted if p in tv.packages() - off - PROTECTED]
    for p in todo:
        print(f"  {wanted[p]:<46} {p}")
    if not args.apply:
        print(f"{len(todo)} to turn off. Preview only; add --apply to do it.")
        return
    for p in todo:
        # Recorded first, so an interrupted run can still be undone.
        if p not in state["disabled"]:
            state["disabled"].append(p)
        save(state)
        tv.shell(f"pm disable-user --user 0 {p}")
    now_off = tv.packages("-d")
    failed = [p for p in todo if p not in now_off]
    state["disabled"] = [p for p in state["disabled"] if p not in failed]
    save(state)
    print(f"Turned off {len(todo) - len(failed)} of {len(todo)}.")
    for p in failed:
        print("  Fire OS refused:", p)


def speed(tv, state, args):
    if not args.apply:
        print("Would turn animations off, clear app caches and close background apps.\n"
              "Preview only; add --apply to do it.")
        return
    show_memory(tv, "Before")
    for key in ANIMATIONS:
        state["settings"].setdefault(key, tv.shell(f"settings get global {key}"))
        save(state)
        tv.shell(f"settings put global {key} {ANIMATION_SPEED}")
        if tv.shell(f"settings get global {key}") != ANIMATION_SPEED:
            print("  Fire OS refused:", key)
    tv.shell("pm trim-caches 999999999999")
    tv.shell("am kill-all")
    show_memory(tv, "After")


def undo(tv, state, args):
    for p in state["disabled"]:
        tv.shell(f"pm enable {p}")
    still_off = tv.packages("-d")
    before = len(state["disabled"])
    state["disabled"] = [p for p in state["disabled"] if p in still_off]
    save(state)
    for key, old in list(state["settings"].items()):
        tv.shell(f"settings delete global {key}" if old == "null"
                 else f"settings put global {key} {old}")
        if tv.shell(f"settings get global {key}") == old:
            del state["settings"][key]
            save(state)
    print(f"Turned {before - len(state['disabled'])} apps back on.")
    left = state["disabled"] + list(state["settings"])
    if left:
        die("could not restore: " + ", ".join(left))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tv", help="TV address, if it is not found automatically")
    sub = ap.add_subparsers(dest="command", required=True)
    sub.add_parser("scan").set_defaults(run=scan)
    c = sub.add_parser("clean")
    c.set_defaults(run=clean)
    c.add_argument("--alexa", action="store_true", help="also turn off Alexa voice")
    c.add_argument("--app", action="append", default=[], metavar="PACKAGE",
                   help="also turn off this app; repeat for more")
    c.add_argument("--apply", action="store_true")
    s = sub.add_parser("speed")
    s.set_defaults(run=speed)
    s.add_argument("--apply", action="store_true")
    sub.add_parser("undo").set_defaults(run=undo)
    args = ap.parse_args(argv)

    state = load()
    address = args.tv or state["tv"]
    if not address:
        found = discover()
        if len(found) != 1:
            die(f"found {found or 'no TV'} with ADB Debugging on; pass --tv ADDRESS")
        address = found[0]
    if ":" not in address:
        address += ":5555"
    if state["tv"] not in (None, address) and (state["disabled"] or state["settings"]):
        die(f"firefly-state.json holds changes made to {state['tv']}. If that is the same TV with "
            "a new address, edit \"tv\" in that file; otherwise undo there first.")
    tv = TV(address)
    tv.connect()
    state["tv"] = address
    save(state)
    args.run(tv, state, args)


if __name__ == "__main__":
    main()
