from os.path import abspath
import subprocess


def inputs(build, *objects):
    lines = subprocess.check_output(["ninja", "-t", "deps", *objects], cwd=build, text=True).splitlines()
    return "\n".join(f"    {abspath(build / line.strip())}" if line.startswith("    ") else line for line in lines)
