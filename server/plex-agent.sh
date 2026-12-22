#!/usr/bin/env bash

# Run every minute by the LaunchAgent that plex-setup.sh installs.
#   1. Mounts the NAS media share if it isn't mounted.
#   2. Starts Plex if it isn't running, but only once the media is mounted and
#      Plex is enabled (plex-setup.sh enable). Until then this Mac never starts
#      a second copy of the server that is still live elsewhere.

set -uo pipefail

CONF_DIR="$HOME/.config/macsetup"
# shellcheck source=/dev/null
source "$CONF_DIR/plex.conf"   # NAS_HOST, NAS_USER, NAS_PATH

MOUNT_POINT="/Volumes/$(basename "$NAS_PATH")"
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }
mounted() { [[ "$(/sbin/mount)" == *" on $MOUNT_POINT (smbfs"* ]]; }

if ! mounted; then
    # Without this check macOS puts up a dialog when the NAS is unreachable.
    if ! /usr/bin/nc -z -G 3 "$NAS_HOST" 445 &>/dev/null; then
        log "NAS $NAS_HOST not reachable"
        exit 0
    fi
    # A leftover plain folder would push the mount to "<name>-1". rmdir only
    # removes it when empty.
    [[ -d "$MOUNT_POINT" ]] && rmdir "$MOUNT_POINT" 2>/dev/null
    # Reads the password from the login keychain.
    /usr/bin/osascript -e "with timeout of 30 seconds
        mount volume \"smb://$NAS_USER@$NAS_HOST/$NAS_PATH\"
    end timeout" >/dev/null 2>&1
    if mounted; then
        log "Mounted $MOUNT_POINT"
    else
        log "Could not mount $NAS_PATH at $MOUNT_POINT"
        exit 0
    fi
fi

if [[ -f "$CONF_DIR/plex-enabled" ]] && ! /usr/bin/pgrep -qf "/Plex Media Server.app/Contents/MacOS/Plex Media Server"; then
    log "Starting Plex"
    /usr/bin/open -gja "/Applications/Plex Media Server.app"
fi
