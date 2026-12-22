from pathlib import Path
import re
import subprocess
import sys


build = Path(sys.argv[1]).resolve()
iwmtl = Path(__file__).resolve().parents[1]
sources = {path.name: path.read_text() for path in (iwmtl / "shaders").iterdir()}
header = (iwmtl / "shaders.h").read_text()
renderer = "".join(path.read_text() for path in iwmtl.glob("*.m"))


def drift(header, shaders, renderer):
    manifest = re.findall(r"^ {4}X\((\w+), (\w+)\)", header, re.MULTILINE)
    entries = re.findall(r"^(vertex|fragment|kernel)\s+\w+\s+(\w+)\(", shaders, re.MULTILINE)
    used = re.findall(r'(?:newFunctionWithName:|shader\(library, )@"(\w+)"', renderer)
    return (not manifest or sorted(manifest) != sorted((name, stage.capitalize()) for stage, name in entries)
            or sorted(used) != sorted(name for name, _ in manifest))


shaders = "".join(sources.values())
if drift(header, shaders, renderer):
    sys.exit("shader manifest drift")
if set(sources) != set(re.findall(r"shaders/(\w+\.metal)", (iwmtl / "CMakeLists.txt").read_text())):
    sys.exit("shader sources missing from the build")
if "newLibraryWithSource" in renderer:
    sys.exit("runtime shader compilation")
for name in re.findall(r"X\((\w+), ", header):
    if not (drift(header.replace(f"X({name},", "X(renamed,"), shaders, renderer)
            and drift(header, shaders.replace(f" {name}(", " renamed("), renderer)
            and drift(header, shaders, renderer.replace(f'"{name}"', '"renamed"'))):
        sys.exit(f"missed drift of {name}")
print("shader manifest matches the sources and pipelines")
if sys.platform == "darwin":
    subprocess.run([build / "iwmtlshadercheck", build / "iwmtl.metallib"], check=True)
