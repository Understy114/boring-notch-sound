#!/usr/bin/env python3
"""Checks each battery feature on the real battery, through the installed helper. Always ends at a plain 80% limit."""
import datetime, json, os, re, subprocess, sys, time, uuid

FOLDER = "/Library/Application Support/BoringNotchBattery"
SMC = sys.argv[1]  # small tool that prints power controller values, for the MagSafe light
BASE = dict(limit=80, sailing=False, sailingDrop=10, heatProtection=False, maxTemperature=40, drainToLimit=False,
            pauseInSleep=False, stayAwake=False, calibrateEveryDays=0, light="system", schedules=[])
results = []

def run(*args): return subprocess.run(args, capture_output=True, text=True).stdout
def configure(**changes):
    path = FOLDER + "/settings/config.json"
    with open(path + ".new", "w") as f: json.dump({**BASE, **changes}, f)
    os.replace(path + ".new", path)
def command(action): return dict(id=str(uuid.uuid4()).upper(), action=action)
def status(): return json.load(open(FOLDER + "/status.json"))
def active():
    return [int(m[1]) for e in run("pmset", "-g", "battlimit").split("}") if "manualChargeLimit" in e and "Terminated = 1" not in e
            and (m := re.search(r"chargeSocLimitSoc = (\d+)", e))]
def battery():
    text = run("ioreg", "-rn", "AppleSmartBattery")
    amps = int(re.search(r'^\s+"InstantAmperage" = (\d+)', text, re.M)[1])
    return int(re.search(r'^\s+"CurrentCapacity" = (\d+)', text, re.M)[1]), amps - 2**64 if amps > 2**63 else amps
def light(): return int(re.search(r"ACLC.*: ([0-9a-f]+)", run(SMC))[1], 16)
def awake(): return "Battery is charging or draining" in run("pmset", "-g", "assertions")
def fresh(since):
    m = re.search(r'"UpdateTime" = (\d+)', run("ioreg", "-rn", "AppleSmartBattery"))
    return m and int(m[1]) > since

def check(name, test, macos=None, current=None, timeout=330):
    """macos: the limit macOS must report. current: a test on the battery current, read only after macOS accepted that limit."""
    began, accepted, ok = time.time(), None, False
    while time.time() - began < timeout:
        try:
            wanted = macos() if callable(macos) else macos
            if accepted is None and (wanted is None or wanted in active()): accepted = time.time()
            ok = accepted is not None and test() and (current is None or (fresh(accepted + 15) and current(battery()[1])))
        except Exception: ok = False
        if ok: break
        time.sleep(3)
    s = status(); results.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}  [after {round(time.time() - began)}s: {battery()[0]}% {battery()[1]} mA, limit {s['limit']}, macOS {active()}, light {light()}, {s['activity']}]", flush=True)

charging, idle, draining = (lambda a: a > 100), (lambda a: abs(a) < 60), (lambda a: a < -200)
mode = lambda name: (lambda: status()["mode"] == name)
always = lambda: True
now = lambda: status()["limit"]

try:
    configure(limit=95, light="status", stayAwake=True)
    check("raising the limit charges, light orange, stays awake", lambda: light() == 4 and awake(), 95, charging)
    configure(limit=95, light="status", heatProtection=True, maxTemperature=30)
    check("heat protection stops charging", lambda: status()["activity"].startswith("Paused") and not awake(), now, lambda a: a < 60)
    configure(limit=95); check("charging resumes after heat", always, 95, charging)
    configure(limit=80); check("above the limit it holds", lambda: status()["activity"].startswith("Holding"), now, lambda a: a < 60)
    configure(limit=80, drainToLimit=True); check("automatic drain runs on the battery while plugged in", always, 80, draining)
    configure(limit=75, command=command("discharge")); check("Drain button", mode("discharge"), 75, draining)
    configure(limit=75, command=command("cancel")); check("Stop button ends the drain", mode("normal"), now, idle)
    configure(limit=75, command=command("topUp")); check("Top up", mode("topUp"), 100, charging)
    configure(limit=75, command=command("cancel")); check("Stop button ends the top up", mode("normal"), now, lambda a: a < 60)
    level = battery()[0]
    configure(limit=min(level, 100), sailing=True, sailingDrop=5); check("sailing holds at the limit", lambda: status()["activity"].startswith("Sailing"), now, lambda a: a < 60)
    due = datetime.datetime.now() + datetime.timedelta(minutes=2)
    item = dict(id=str(uuid.uuid4()).upper(), action="topUp", value=90, minute=due.hour * 60 + due.minute, weekdays=[due.isoweekday() % 7 + 1], enabled=True)
    configure(schedules=[item]); check("a schedule runs on time, not early", lambda: status()["mode"] == "topUp" and datetime.datetime.now() >= due.replace(second=0, microsecond=0), 100, charging)
finally:
    configure(limit=80, command=command("cancel"), drainToLimit=True)
    check("back at a plain 80% limit", lambda: status()["limit"] == 80 and status()["mode"] == "normal", 80)
    configure(limit=80)
    print(f"RESULT: {sum(results)} of {len(results)} passed")
