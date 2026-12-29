"""Runs the program on the phone or emulator that adb is connected to, and looks
at what it says about the apps there.

    python3 phone/check.py <program> [folder for the pictures]

Names no app, unless there's a folder. Then it writes the icons to it.
"""
import os
import struct
import subprocess
import sys
import time

ADB = os.environ.get("ADB", "adb").split()
PLACE = "/data/local/tmp/domo-app-icons-check.jar"
LAUNCHABLE = "query-activities --brief --components -a android.intent.action.MAIN -c android.intent.category.LAUNCHER"


def shell(command):
    return subprocess.run([*ADB, "exec-out", command], stdout=subprocess.PIPE, check=True).stdout


def blocks(data):
    at = 0
    while at < len(data):
        (length,) = struct.unpack_from(">I", data, at)
        assert length < 1 << 22 and at + 4 + length <= len(data), f"no block of {length} at {at} of {len(data)}"
        yield data[at + 4:at + 4 + length]
        at += 4 + length


def read(*packages):
    data = list(blocks(shell(f"CLASSPATH={PLACE} app_process / domo.AppIcons {' '.join(packages)} 2>/dev/null")))
    assert len(data) % 3 == 0, len(data)
    return [(data[i].decode(), data[i + 1].decode(), data[i + 2]) for i in range(0, len(data), 3)]


program, folder = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None
user = shell("id -u").decode().strip()
assert user == "2000", f"adb runs as {user} here, which isn't the usual user without root"
subprocess.run([*ADB, "push", program, PLACE], stdout=subprocess.DEVNULL, check=True)
try:
    # Right after a start, some apps still come and go.
    for _ in range(4):
        start = time.time()
        apps = read()
        took = time.time() - start
        listed = shell(f"cmd package {LAUNCHABLE} 2>/dev/null; true").decode().split()
        listed = {f"{package}/{package if name.startswith('.') else ''}{name}" for package, name in (line.split("/", 1) for line in listed if "/" in line)}
        if listed == {component for component, _, _ in apps}:
            break
        time.sleep(4)
    one = read(apps[0][0].split("/")[0]) if apps else []
finally:
    shell(f"rm -f {PLACE}")

pictures = [icon for _, _, icon in apps if icon]
squares = sum(icon[25] == 2 for icon in pictures)
android = shell("getprop ro.build.version.release").decode().strip()
print(f"Android {android}: {len(apps)} apps in {took:.1f} s, {sum(bool(name) for _, name, _ in apps)} with a name, "
      f"{len(pictures)} with an icon, {squares} of them full squares, {sum(map(len, pictures)) // 1024} KB")
if folder:
    os.makedirs(folder, exist_ok=True)
    for component, name, icon in apps:
        print(f"  {component}: {name}")
        with open(os.path.join(folder, component.replace("/", "_") + ".png"), "wb") as file:
            file.write(icon)

assert apps and len(pictures) == len(apps) and all(name for _, name, _ in apps)
assert all(icon.startswith(b"\x89PNG") and struct.unpack(">II", icon[16:24]) == (192, 192) for icon in pictures)
# Old versions can't list them in a word.
assert not listed or listed == {component for component, _, _ in apps}, listed ^ {component for component, _, _ in apps}
assert one and {component for component, _, _ in one} <= {component for component, _, _ in apps} and len(one) < max(len(apps), 2)
