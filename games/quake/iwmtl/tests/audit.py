from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile


build = Path(sys.argv[1]).resolve()
iwmtl = Path(__file__).resolve().parents[1]
quake = build.parent / "src/Quake"
sdl = build / "_deps/sdl2-build"
darwin = sys.platform == "darwin"
api = r"\b_?(?:gl[A-Z]|GL_[A-Z]|GLMesh_|egl[A-Z]|vk[A-Z]|VK_|glmt|CGL|NSOpenGL)"
libraries = r"(?:\blib|-l|-framework[ ,]|/)(?:GL(?![a-z])|OpenGL|EGL|GLES|vulkan|MoltenVK|glmt)"


def run(*args):
    return subprocess.check_output(args, cwd=build, text=True)


def reject(pattern, output):
    match = re.search(rf"(?:{pattern})\S*", output)
    if match:
        sys.exit(f"forbidden graphics dependency: {match[0]}")


def symbols(*paths, pattern=api + r"|\b_?SDL_(?:GL|Vulkan)_"):
    output = run("nm", *paths)
    if not output.strip():
        sys.exit("no symbols to audit")
    reject(pattern, output)


def macho(target):
    if run("lipo", "-archs", target).split() != ["arm64"]:
        sys.exit(f"{target} is not arm64")
    load = run("otool", "-l", target)
    if "cmd LC_MAIN" not in load or not re.search(r"\bminos 15\.0\n", load) or "cmd LC_RPATH" in load:
        sys.exit(f"wrong entry command, deployment target or rpath in {target}:\n{load}")
    names = run("nm", target)
    if not re.search(r" T _main$", names, re.MULTILINE) or re.search(r"\b_SDL_main\b", names):
        sys.exit(f"wrong entry point in {target}")
    linked = run("otool", "-L", target)
    paths = [line.split()[0] for line in linked.splitlines()[1:]]
    if not paths or not all(path.startswith(("/usr/lib/", "/System/Library/")) for path in paths):
        sys.exit(f"non-system linkage in {target}:\n{linked}")
    reject(libraries, linked)
    symbols(target, pattern=api)
    data = (build / target).read_bytes()
    for path in ("/Users/", "/opt/homebrew", "/usr/local", str(Path.home()), str(build.parent)):
        if path.encode() in data:
            sys.exit(f"{target} leaks {path}")


def elf(target):
    linked = run("ldd", target)
    if str(sdl / "libSDL2") not in linked or "not found" in linked:
        sys.exit(linked)
    reject(libraries, linked)
    symbols(target)


def audit(target, entry):
    names = (iwmtl / "sources.txt").read_text().splitlines()
    if darwin:
        names[names.index("pl_linux.c")] = "pl_osx.m"
    expected = {quake / name for name in names}
    expected.update([iwmtl / "frontend.c", iwmtl / "mtl_null.c", *entry])
    commands = run("ninja", "-t", "commands", target).splitlines()
    objects = []
    for line in commands:
        if " -c " not in line:
            continue
        args = shlex.split(line)
        obj = args[args.index("-o") + 1]
        if obj.startswith("_deps/"):
            continue
        source = (build / args[args.index("-c") + 1]).resolve()
        if source not in expected:
            sys.exit(f"unexpected source in {target}: {source}")
        expected.remove(source)
        objects.append(obj)
    if expected:
        sys.exit(f"missing sources in {target}: {expected}")
    link = commands[-1]
    if f"-o {target} " not in link or not all(obj in link for obj in objects):
        sys.exit(f"incomplete link for {target}")
    reject(libraries, link)
    deps = run("ninja", "-t", "deps", *objects)
    if str(sdl / "include/SDL2/SDL.h") not in deps or "deps not found" in deps:
        sys.exit("missing pinned SDL headers or Ninja dependency records")
    deps = "\n".join(line for line in deps.splitlines() if ".sdk/" not in line)
    reject(r"/(?:GL/|GLES|EGL/|OpenGL|SDL_opengl|SDL_vulkan|vulkan/|glquake\.h|glmt|MoltenVK)", deps)
    symbols(*objects)
    (macho if darwin else elf)(target)
    print(f"{target}: {len(objects)} objects, Ninja inputs, linkage and symbols passed")


config = (sdl / "include-config-release/SDL2/SDL_config.h").read_text()
reject(r"#define SDL_VIDEO_(?:OPENGL|VULKAN)", config)
symbols(sdl / ("libSDL2.a" if darwin else "libSDL2-2.0.so.0"), pattern=api)
audit("ironwail", [quake / "main_sdl.c", quake / "common.c"])
audit("ironwail-test", [iwmtl / "tests/boot.c", build / "fixture.c"])

for library in ("libGL.so.1", "libvulkan.so.1", "-lOpenGL", "-lEGL", "-framework OpenGL", "/OpenGL.framework"):
    if not re.search(libraries, library):
        sys.exit(f"missed forbidden library {library}")

with tempfile.TemporaryDirectory(dir=build) as temp:
    obj = Path(temp) / "forbidden.o"
    for name in ("glDrawArrays", "vkCreateInstance", "SDL_GL_CreateContext"):
        subprocess.run(["cc", "-x", "c", "-c", "-", "-o", obj], check=True,
                       input=f"extern void {name}(void); void forbidden(void) {{ {name}(); }}", text=True)
        try:
            symbols(obj)
        except SystemExit as error:
            if name not in str(error):
                raise
        else:
            sys.exit(f"missed forbidden symbol {name}")
    print("forbidden symbol fixtures rejected")
