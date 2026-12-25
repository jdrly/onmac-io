from collections import Counter
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

from depends import inputs as dependencies


build = Path(sys.argv[1]).resolve()
root = Path(__file__).resolve().parents[2]
quake = build.parent / "src/Quake"
retained = ["ezQuake-GPL-2.0.txt", "applauncher-LGPL-2.1.txt", "Sparkle-LICENSE.txt", "BarlowCondensed-OFL.txt"]


def compiled():
    commands = subprocess.check_output(["ninja", "-t", "commands", "ironwail"], cwd=build, text=True).splitlines()
    link = {Path(arg).name for arg in shlex.split(commands[-1])}
    inputs = {name for name in link if name.endswith(".a")}
    if any(name.startswith("libSDL2-2.0.so") for name in link):
        inputs.add("libSDL2.a")
    objects = [args[args.index("-o") + 1] for args in map(shlex.split, commands) if "-c" in args]
    for path in set(re.findall(rf"^ +({re.escape(str(quake))}/\S+)$", dependencies(build, *objects), re.MULTILINE)):
        text = Path(path).read_text(errors="replace")
        if re.search("copyright|public domain", text, re.IGNORECASE) and "GNU General Public License" not in text:
            inputs.add(Path(path).name)
    return inputs


def compare(what, expected, actual):
    count = Counter(actual)
    return [f"duplicate {what} {name}" for name in count if count[name] > 1] + \
           [f"missing {what} {name}" for name in sorted(set(expected) - set(count))] + \
           [f"unexpected {what} {name}" for name in sorted(set(count) - set(expected))]


def problems(licensing, swift, staged):
    section = licensing.split("\n### Quake: Ironwail\n")[1].split("\n## ")[0]
    rows = [line.strip("| ").split(" | ") for line in section.splitlines() if line.startswith("| `")]
    notices = [row[4].strip("`") for row in rows]
    files = {path.name: path.read_text() for path in staged.iterdir()}
    return compare("inventory row", files, notices) + \
        compare("compiled source", inputs, [name for row in rows for name in re.findall("`(.+?)`", row[3])]) + \
        compare("Legal notice", [*retained, *notices], re.findall(r'filenames: \["(.+)"\]', swift)) + \
        [f"empty notice {name}" for name, text in files.items() if "copyright" not in text.lower()]


inputs = compiled()
licensing = (root.parents[1] / "LICENSING.md").read_text()
swift = (root / "app/Q1NativeOnboardingViews.swift").read_text()
if found := problems(licensing, swift, build / "licenses"):
    sys.exit("\n".join(found))

row = next(line for line in licensing.splitlines(True) if "`stb-MIT.txt`" in line)
spec = 'filenames: ["stb-MIT.txt"]'
with tempfile.TemporaryDirectory() as temp:
    staged = Path(temp) / "licenses"
    shutil.copytree(build / "licenses", staged)

    def reject(error, licensing=licensing, swift=swift):
        found = problems(licensing, swift, staged)
        if error not in found:
            sys.exit(f"expected {error}, got {found}")

    reject("duplicate inventory row stb-MIT.txt", licensing.replace(row, row * 2))
    reject("missing inventory row stb-MIT.txt", licensing.replace(row, ""))
    reject("unexpected compiled source mikmod.h", licensing.replace("`jsmn.h`", "`jsmn.h`, `mikmod.h`"))
    reject("missing compiled source stb_image.h", licensing.replace("`stb_image.h`, ", ""))
    reject("duplicate Legal notice stb-MIT.txt", swift=f"{swift}{spec}")
    reject("missing Legal notice stb-MIT.txt", swift=swift.replace(spec, ""))
    reject("unexpected Legal notice other.txt", swift=f'{swift}filenames: ["other.txt"]')
    notice = staged / "stb-MIT.txt"
    notice.write_text("")
    reject("empty notice stb-MIT.txt")
    notice.rename(staged / "other.txt")
    reject("unexpected inventory row stb-MIT.txt")
    reject("missing inventory row other.txt")
print(f"{len(list((build / 'licenses').iterdir()))} notices match {len(inputs)} compiled inputs and the Legal drawer")
