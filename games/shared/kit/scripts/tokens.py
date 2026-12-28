#!/usr/bin/env python3
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

USAGE = "usage: tokens.py <pen|swift|check>"

KIT = pathlib.Path(__file__).resolve().parent.parent
REPO = KIT.parent.parent.parent
PEN = REPO / "docs" / "designs" / "quakeonmac.pen"
JSON = KIT / "tokens.json"
SWIFT = KIT / "Sources" / "Tokens.swift"

COLOURS = [
    ("bg", "bg"), ("bg-raised", "bgRaised"), ("surface", "surface"), ("surface-hi", "surfaceHi"),
    ("border", "border"), ("fg", "fg"), ("fg2", "fg2"), ("fg3", "fg3"), ("accent", "accent"),
    ("accent-hi", "accentHi"), ("on-accent", "onAccent"), ("accent-text", "accentText"),
    ("accent-quiet", "accentQuiet"), ("bg-clear", "bgClear"), ("bg-veil", "bgVeil"),
    ("menu", "menu"), ("good", "good"), ("warning", "warning"), ("danger", "danger"),
]
NUMBERS = [("r-window", "radiusWindow"), ("r-panel", "radiusPanel"), ("r-btn", "radiusButton")]
STRINGS = [("font-body", "fontBody"), ("font-display", "fontDisplay")]


def read_pen():
    if not PEN.is_file() or not shutil.which("pen"):
        return None
    calls = 'execute({ input: "Print(\'@@\' + JSON.stringify(GetVariables()))" })\nexit()\n'
    with tempfile.TemporaryDirectory() as scratch:
        out = subprocess.run(["pen", "interactive", "-i", str(PEN), "-o", f"{scratch}/read.pen"], input=calls,
                             capture_output=True, text=True, check=True).stdout
    line = next(l for l in out.splitlines() if l.startswith("@@"))
    data = json.loads(line[2:].strip())
    return data if data.get("variables") else None


def canonical(data):
    return json.dumps(data, indent=1, sort_keys=True) + "\n"


def rgba(value):
    value = value.lstrip("#")
    if len(value) == 6:
        value += "FF"
    assert len(value) == 8, value
    return "0x" + value.upper()


def swift(data):
    variables, themes = data["variables"], data["themes"]["game"]

    def colour(name, theme):
        value = variables[name]["value"]
        if isinstance(value, str):
            return value
        return next(v["value"] for v in value if v["theme"]["game"] == theme)

    lines = [
        "import SwiftUI",
        "",
        "extension Theme {",
    ]
    for theme in themes:
        lines.append(f"  static let {theme} = Theme(")
        lines.append(f'    id: "{theme}",')
        fields = [f"    {field}: Color(rgba: {rgba(colour(name, theme))})" for name, field in COLOURS]
        lines.append(",\n".join(fields))
        lines.append("  )")
    lines.append("  static let all: [Theme] = [" + ", ".join("." + t for t in themes) + "]")
    lines.append("}")
    lines.append("")
    lines.append("enum Tokens {")
    for name, field in NUMBERS:
        lines.append(f"  static let {field}: CGFloat = {variables[name]['value']}")
    for name, field in STRINGS:
        lines.append(f'  static let {field} = "{variables[name]["value"]}"')
    lines.append("}")
    known = {n for n, _ in COLOURS + NUMBERS + STRINGS}
    unknown = sorted(set(variables) - known)
    if unknown:
        sys.exit(f"the pen file has variables the kit does not know: {', '.join(unknown)}")
    return "\n".join(lines) + "\n"


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "pen":
        data = read_pen()
        if data is None:
            sys.exit("the pen CLI or a design file with variables is not on this machine")
        JSON.write_text(canonical(data))
        print(f"wrote {JSON}")
    elif command == "swift":
        SWIFT.write_text(swift(json.loads(JSON.read_text())))
        print(f"wrote {SWIFT}")
    elif command == "check":
        data = json.loads(JSON.read_text())
        if SWIFT.read_text() != swift(data):
            sys.exit("Tokens.swift is not what tokens.json gives: run tokens.py swift")
        pen = read_pen()
        if pen is None:
            print("Tokens.swift matches tokens.json (no pen CLI or no design file with variables here to compare)")
        elif canonical(pen) != JSON.read_text():
            sys.exit("tokens.json is not what the pen file holds: run tokens.py pen, then swift")
        else:
            print("Tokens.swift matches tokens.json, and tokens.json matches the pen file")
    else:
        sys.exit(USAGE)


main()
