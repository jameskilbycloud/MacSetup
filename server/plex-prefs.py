"""Convert a Linux Plex Preferences.xml into a macOS preferences plist.

Usage: plex-prefs.py Preferences.xml out.plist

Linux stores every setting as an XML attribute (text). macOS stores them typed.
Whole numbers other than identity values become integers, which macOS also
accepts for true/false settings. Prints setting names, never secret values.
"""
import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ET

# Must stay text even if they look numeric.
TEXT = re.compile(r"(Identifier|Token|Username|Mail|UUID|Name|Version|Home|Hash|Path|Directory|"
                  r"Language|Networks|Interface|Libraries)$", re.I)
# Tied to the old host: GPU, container paths, network, last-run state.
DROP = re.compile(r"^(HardwareDevicePath|TranscoderTempDirectory|ButlerDatabaseBackupPath|"
                  r"PreferredNetworkInterface|LastAutomaticMappedPort)$")
REQUIRED = ("MachineIdentifier", "ProcessedMachineIdentifier", "PlexOnlineToken")

source, target = sys.argv[1:3]
attributes = ET.parse(source).getroot().attrib
missing = [key for key in REQUIRED if not attributes.get(key)]
if missing:
    sys.exit(f"Missing from {source}: {', '.join(missing)}")

result, dropped = {}, []
for key, value in attributes.items():
    if DROP.match(key):
        dropped.append(key)
    elif re.fullmatch(r"-?(0|[1-9]\d{0,17})", value) and not TEXT.search(key):
        result[key] = int(value)
    else:
        result[key] = value

# A missing NAS mount must never empty the libraries.
result["autoEmptyTrash"] = 0

fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "wb") as handle:
    plistlib.dump(result, handle)

print(f"Converted {len(result)} settings: {', '.join(sorted(result))}")
print(f"Dropped: {', '.join(dropped) or 'none'}")
for key in ("customConnections", "allowedNetworks", "LanNetworksBandwidth",
            "secureConnections", "ManualPortMappingMode", "ManualPortMappingPort"):
    if key in result:
        print(f"  {key} = {result[key]}")
