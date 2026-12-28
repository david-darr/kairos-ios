"""What a Live Activity costs the simulator: processor time and memory of every process inside it.

cost.py watch <udid> <file>    writes one line per process every two seconds, until it is stopped
cost.py report <file> <log>    adds them up between the test's marks ("MARK <name> <unix time>")
The simulator's processes are processes of the Mac, so this counts what iOS spends on drawing the island too
(SpringBoard, chronod, backboardd). It says nothing about a battery.
"""
import re
import subprocess
import sys
import time
from collections import defaultdict


DRAWING = {"SpringBoard", "backboardd", "chronod", "liveactivitiesd", "Widget extension"}


def seconds(text):
    """ps writes [days-][hours:]minutes:seconds.hundredths."""
    days, _, rest = text.rpartition("-")
    total = 0.0
    for part in rest.split(":"):
        total = total * 60 + float(part)
    return total + int(days or 0) * 86400


def inside(path, udid):
    return "RuntimeRoot" in path or udid in path or "KairosAgents.app" in path


def name_of(path):
    return "Widget extension" if "KairosWidgets.appex" in path else path.rsplit("/", 1)[-1].strip()


def watch(udid, out):
    with open(out, "w", encoding="utf-8") as file:
        turn = 0
        while True:
            now = time.time()
            found = subprocess.run(["ps", "-axo", "pid=,time=,rss=,comm="], capture_output=True, text=True).stdout
            for line in found.splitlines():
                parts = line.split(None, 3)
                if len(parts) < 4 or not inside(parts[3], udid):
                    continue
                pid, used, rss, path = parts
                own = ""
                # The memory iOS counts against an extension's limit, not only what lies in RAM.
                if turn % 5 == 0 and "KairosWidgets.appex" in path:
                    told = subprocess.run(["footprint", "-p", pid], capture_output=True, text=True).stdout
                    match = re.search(r"[Ff]ootprint:\s*([\d.]+)\s*(KB|MB|GB)", told)
                    if match:
                        own = str(float(match[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[match[2]])
                file.write(f"{now:.2f}\t{pid}\t{seconds(used):.2f}\t{int(rss) / 1024:.1f}\t{own}\t{name_of(path)}\n")
            file.flush()
            turn += 1
            time.sleep(2)


def report(data, log):
    title = data.rsplit("/", 1)[-1].removesuffix("-cost.txt")
    with open(log, encoding="utf-8", errors="replace") as file:
        marks = [(m[1], float(m[2])) for m in re.finditer(r"MARK (\w+) ([\d.]+)", file.read())]
    rows = []
    with open(data, encoding="utf-8") as file:
        for line in file:
            at, pid, used, rss, own, name = line.rstrip("\n").split("\t")
            rows.append((float(at), pid, float(used), float(rss), own, name))
    for (part, begin), (_, end) in zip(marks, marks[1:]):
        first, last, spent = {}, {}, defaultdict(float)
        peak, foot = 0.0, 0.0
        times = sorted({row[0] for row in rows if begin <= row[0] <= end})
        if len(times) < 2:
            print(f"MEASURED cost {part}: no samples")
            continue
        for at, pid, used, rss, own, name in rows:
            if not begin <= at <= end:
                continue
            # A process that came up in between is counted from nothing.
            first.setdefault((pid, name), used if at == times[0] else 0.0)
            last[(pid, name)] = used
            if name == "Widget extension":
                peak = max(peak, rss)
                foot = max(foot, float(own or 0))
        for key, used in last.items():
            spent[key[1]] += used - first[key]
        # What draws the island and the Lock Screen; the rest is whatever else the simulator was busy with.
        drawing = {name: used for name, used in spent.items() if name in DRAWING or name.startswith("WidgetRenderer")}
        lasted = times[-1] - times[0]
        top = ", ".join(f"{name} {used:.2f}" for name, used in sorted(drawing.items()))
        print(f"MEASURED cost {title} {part}: {lasted:.0f} s, drawing {sum(drawing.values()):.2f} s of processor, extension {spent['Widget extension']:.2f} s, "
              f"app {spent['KairosAgents']:.2f} s, in memory {peak:.0f} MB, footprint {foot:.1f} MB | {top} | everything {sum(spent.values()):.1f}")


if __name__ == "__main__":
    watch(*sys.argv[2:]) if sys.argv[1] == "watch" else report(*sys.argv[2:])
