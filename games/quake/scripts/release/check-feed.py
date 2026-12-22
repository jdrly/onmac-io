import base64
from pathlib import Path
import sys
from xml.etree import ElementTree

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
cast, image, notes = map(Path, sys.argv[1:4])
version, prefix = sys.argv[4:]


def expect(name, found, wanted):
    if found != wanted:
        sys.exit(f"{cast.name}: {name} is {found!r}, not {wanted!r}")


items = ElementTree.parse(cast).findall("channel/item")
expect("the number of updates", len(items), 1)
for name, value in {"version": version, "shortVersionString": version, "minimumSystemVersion": "15.0", "hardwareRequirements": "arm64"}.items():
    expect(name, items[0].findtext(SPARKLE + name), value)
expect("the description", items[0].findtext("description", "").strip(), notes.read_text().strip())
enclosures = list(items[0].iter("enclosure"))
expect("the number of downloads", len(enclosures), 1)
expect("the download", enclosures[0].get("url"), prefix + image.name)
expect("the length", enclosures[0].get("length"), str(image.stat().st_size))
expect("the signature length", len(base64.b64decode(enclosures[0].get(SPARKLE + "edSignature", ""))), 64)
print(f"ok    {cast.name} offers {image.name} {version} with its release notes")
