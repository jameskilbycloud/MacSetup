#!/usr/bin/env bash

# MacSetup (server) — NAS media mount and Plex start-up
#
#   plex-setup.sh           install the mount, the /media link and the agent
#   plex-setup.sh enable    let the agent start Plex (and keep it running)
#   plex-setup.sh disable   stop Plex and keep it stopped (rollback)
#
# Plex's database stores paths as /media/..., from its Docker days. macOS won't
# allow a folder in /, so /etc/synthetic.conf provides a /media link instead.

set -euo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
REPO_ROOT="$( cd "$SCRIPT_DIR/.." && pwd )"

for dep in "$REPO_ROOT/lib.sh" "$SCRIPT_DIR/lib-server.sh"; do
    if [[ ! -f "$dep" ]]; then
        echo "Error: missing $dep (required by this script)" >&2
        exit 1
    fi
done
# shellcheck source=../lib.sh
source "$REPO_ROOT/lib.sh"
# shellcheck source=lib-server.sh
source "$SCRIPT_DIR/lib-server.sh"

LABEL="cloud.jameskilby.macsetup.plex"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
CONF_DIR="$HOME/.config/macsetup"
RUN_DIR="$HOME/.local/share/macsetup"
LOG_DIR="$HOME/Library/Logs/MacSetup"

write_conf() {
    mkdir -p "$CONF_DIR" "$RUN_DIR" "$LOG_DIR"
    if [[ -f "$CONF_DIR/plex.conf" ]]; then
        log_info "Using $CONF_DIR/plex.conf"
        return 0
    fi
    local host path user
    host="$(prompt_default "NAS address" "192.168.60.1")"
    path="$(prompt_default "Share and folder holding the media" "data/media")"
    user="$(prompt_default "SMB user")"
    if [[ ! "$user" =~ ^[A-Za-z0-9._-]+$ ]]; then
        log_error "An SMB user is required (letters, digits, dot, dash, underscore)"
        exit 1
    fi
    printf 'NAS_HOST=%q\nNAS_PATH=%q\nNAS_USER=%q\n' "$host" "$path" "$user" > "$CONF_DIR/plex.conf"
}

check_keychain() {
    # shellcheck source=/dev/null
    source "$CONF_DIR/plex.conf"
    if security find-internet-password -s "$NAS_HOST" -a "$NAS_USER" -r "smb " &>/dev/null; then
        log_success "NAS password is in the keychain"
        return 0
    fi
    log_warning "The NAS password is not in the keychain yet."
    log_info "In Finder: Go → Connect to Server → smb://$NAS_USER@$NAS_HOST/$NAS_PATH"
    log_info "Tick 'Remember this password in my keychain', connect, then re-run this script."
    exit 1
}

link_media() {
    local name
    name="$(basename "$NAS_PATH")"
    if grep -qE '^media[[:space:]]' /etc/synthetic.conf 2>/dev/null; then
        log_info "/media is already in /etc/synthetic.conf"
    else
        require_sudo
        printf 'media\tVolumes/%s\n' "$name" | sudo tee -a /etc/synthetic.conf >/dev/null
        sudo chown root:wheel /etc/synthetic.conf
        sudo chmod 644 /etc/synthetic.conf
        log_success "Added /media to /etc/synthetic.conf"
    fi
    if [[ ! -L /media ]]; then
        log_warning "/media appears after the next reboot"
    fi
}

write_agent() {
    install -m 755 "$SCRIPT_DIR/plex-agent.sh" "$RUN_DIR/plex-agent.sh"
    mkdir -p "$(dirname "$PLIST")"
    cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$RUN_DIR/plex-agent.sh</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>StartInterval</key><integer>60</integer>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardOutPath</key><string>$LOG_DIR/plex-agent.log</string>
    <key>StandardErrorPath</key><string>$LOG_DIR/plex-agent.log</string>
</dict>
</plist>
PLIST_EOF
    plutil -lint -s "$PLIST"
}

main() {
    require_apple_silicon
    case "${1:-install}" in
        install)
            log_header "Plex media mount and start-up"
            write_conf
            check_keychain
            link_media
            write_agent
            # Keep the Sunday `brew upgrade` away from Plex; update it from its own UI.
            require_brew
            try "Pin Plex in Homebrew" brew pin --cask plex-media-server
            reload_agent "$LABEL" "$PLIST"
            warn_if_no_autologin
            ;;
        enable)
            touch "$CONF_DIR/plex-enabled"
            launchctl kickstart "gui/$(id -u)/$LABEL"
            log_success "Plex enabled — the agent starts it once the media is mounted"
            ;;
        disable)
            rm -f "$CONF_DIR/plex-enabled"
            osascript -e 'tell application "Plex Media Server" to quit' &>/dev/null || true
            log_success "Plex disabled and asked to quit"
            ;;
        *)
            log_error "Usage: $0 [install|enable|disable]"
            exit 1
            ;;
    esac
}

main "$@"
