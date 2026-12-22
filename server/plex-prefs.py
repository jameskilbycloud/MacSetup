"""Convert Linux Plex settings into a macOS preferences plist.

Usage: plex-prefs.py Preferences.xml Preferences.json out.plist

Linux keeps settings twice: Preferences.xml (complete, but every value is text)
and Preferences.json (typed, but not complete). macOS needs typed values, so
the JSON value wins, and whole numbers found only in the XML become integers.
Prints setting names and types, never values.
"""
import json
import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ET

# Tied to the old host: GPU, container paths, network, last-run state.
DROP = re.compile(r"^(HardwareDevicePath|TranscoderTempDirectory|ButlerDatabaseBackupPath|"
                  r"PreferredNetworkInterface|LastAutomaticMappedPort|_.*-TranscodeCountLimit)$")
REQUIRED = ("MachineIdentifier", "ProcessedMachineIdentifier", "PlexOnlineToken")


def as_text(value):
    return str(int(value)) if isinstance(value, bool) else str(value)


xml_path, json_path, target = sys.argv[1:4]
attributes = ET.parse(xml_path).getroot().attrib
with open(json_path, encoding="utf-8") as handle:
    typed = json.load(handle)

missing = [key for key in REQUIRED if not attributes.get(key)]
if missing:
    sys.exit(f"Missing from {xml_path}: {', '.join(missing)}")

result, dropped, untyped = {}, [], []
for key, value in attributes.items():
    if DROP.match(key):
        dropped.append(key)
    elif key in typed and as_text(typed[key]) == value:
        result[key] = typed[key]
    elif key in typed:
        sys.exit(f"{key} differs between the XML and JSON settings")
    else:
        untyped.append(key)
        result[key] = int(value) if re.fullmatch(r"-?(0|[1-9]\d{0,17})", value) else value

# A missing NAS mount must never empty the libraries.
result["autoEmptyTrash"] = False

fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "wb") as handle:
    plistlib.dump(result, handle)

print("Converted: " + ", ".join(f"{k} ({type(v).__name__})" for k, v in sorted(result.items())))
print(f"Only in the XML: {', '.join(untyped) or 'none'}")
print(f"Dropped: {', '.join(dropped) or 'none'}")
