"""Flips each of Domo's quick tiles on the emulator that adb is connected to, and
back again. The flashlight is only tried where there's one.

    python3 phone/tiles.py <app-icons.dat>

Not for a real phone: this turns off its Wi-Fi and mobile network for a moment.
"""
import os
import subprocess
import sys
import time

here = os.path.dirname(os.path.abspath(__file__))
SCRIPT = open(os.path.join(here, "../Domo/Resources/quick-tiles.txt")).read()
PLACE = "/data/local/tmp/domo-torch-check.jar"


def shell(command, **more):
    return subprocess.run(["adb", "shell", command], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90, **more).stdout


def tiles(*words):
    lines = shell(f"set -- {' '.join(words)}\n{SCRIPT}").split()
    return dict(line.split("=") for line in lines)


def look_into(name, wanted):
    """Tells a slow phone from one that doesn't do it at all."""
    verb = "enable" if wanted == "on" else "disable"
    for command in {"bluetooth": [f"svc bluetooth {verb}", f"cmd bluetooth_manager {verb}"], "wifi": [f"svc wifi {verb}", f"cmd wifi set-wifi-enabled {verb}d"],
                    "data": [f"svc data {verb}", f"cmd phone data {verb}"]}.get(name, []):
        print(f"    {command}: {shell(command + '; echo status $?')[-400:].strip()}")
        for _ in range(4):
            time.sleep(5)
            print(f"      {tiles('state').get(name)}", end="")
        print()
    print("    " + shell("logcat -d -v brief '*:S' AndroidRuntime:E | tail -14").replace("\n", "\n    "))
    print("    " + shell("settings list global | grep -E '^(wifi_on|bluetooth_on|mobile_data|multi_sim|airplane)'").replace("\n", "\n    "))
    print("    " + shell("dumpsys wifi | head -3; dumpsys bluetooth_manager | head -8; dumpsys telephony.registry | grep -E 'mDataConnectionState|mUserMobileDataState' | head -4").replace("\n", "\n    "))


assert shell("getprop ro.kernel.qemu; getprop ro.boot.qemu").split(), "this isn't an emulator"
android = int(shell("getprop ro.build.version.sdk"))
# A phone that charges doesn't save.
shell("dumpsys battery unplug")
failed = []
try:
    before = tiles("state")
    print(f"Android API {android}: {before}")
    assert all(value in ("on", "off") for value in before.values())
    assert {"data", "rotate"} <= set(before)
    assert android < 30 or {"wifi", "dnd", "saver", "location", "dark", "airplane"} <= set(before)
    # Airplane mode comes last, as it turns off others.
    for name in sorted(before, key=lambda name: name == "airplane"):
        if name == "flashlight":
            continue
        for wanted in ("off" if before[name] == "on" else "on", before[name]):
            now = tiles(name, wanted).get(name)
            print(f"  {name} {wanted}: {'done' if now == wanted else f'still {now}'}")
            if now != wanted:
                failed.append(name)
                look_into(name, wanted)
finally:
    shell("dumpsys battery reset")

subprocess.run(["adb", "push", sys.argv[1], PLACE], check=True, stdout=subprocess.DEVNULL)
light = subprocess.Popen(["adb", "shell", f"CLASSPATH={PLACE} exec app_process / domo.Torch"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True)
time.sleep(5)
runs = light.poll() is None
said = light.communicate("\n", timeout=60)[0].strip()
time.sleep(1)
left = "domo.Torch" in shell("ps -A -o ARGS 2>/dev/null || ps")
shell(f"rm -f {PLACE}")
print(f"  flashlight: {'on' if runs else 'not on'}, then status {light.returncode}: {said[-600:]}")
assert not left, "it goes on without its input"
# 3 is for a phone without one.
if not (runs and said.splitlines()[:1] == ["on"] and light.returncode == 0) and light.returncode != 3:
    failed.append("flashlight")
assert not failed, f"{', '.join(failed)} can't be switched"
