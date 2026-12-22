#!/usr/bin/env bash

# MacSetup (server) — native Traefik in front of Plex
#
# Native rather than in Colima: it saves the VM's memory and keeps real client
# IPs. Run again after editing server/traefik/*.yml to redeploy the config.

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

LABEL="cloud.jameskilby.macsetup.traefik"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
STATE_DIR="$HOME/.local/share/macsetup/traefik"
TOKEN_FILE="$STATE_DIR/cf_api_token"
ZONE="jameskilby.cloud"
TRAEFIK_BIN="/opt/homebrew/opt/traefik/bin/traefik"

install_traefik() {
    require_brew
    if [[ ! -x "$TRAEFIK_BIN" ]]; then
        brew install traefik
    fi
    # Weekly maintenance runs `brew upgrade`. Upgrade Traefik on purpose:
    #   brew unpin traefik && brew upgrade traefik && server/traefik-setup.sh
    try "Pin Traefik $("$TRAEFIK_BIN" version | awk '/^Version/{print $2}')" brew pin traefik
}

# The token goes to curl on stdin, so it never shows up in the process list.
token_works() {
    local reply
    reply="$(printf 'header = "Authorization: Bearer %s"\n' "$1" \
        | curl -s --max-time 10 -K - "https://api.cloudflare.com/client/v4/zones?name=$ZONE")" || return 1
    [[ "$reply" == *"\"name\":\"$ZONE\""* ]]
}

install_token() {
    if [[ -s "$TOKEN_FILE" ]]; then
        if token_works "$(cat "$TOKEN_FILE")"; then
            log_info "The saved Cloudflare token works"
            return 0
        fi
        log_warning "Cloudflare rejects the saved token (or can't be reached)"
    fi
    if [[ ! -t 0 ]]; then
        log_error "No Cloudflare token. Run this script in a terminal to enter it."
        exit 1
    fi
    local token
    read -r -s -p "Cloudflare API token (DNS edit on jameskilby.cloud, input hidden): " token
    echo
    if [[ -z "$token" ]]; then
        log_error "Empty token"
        exit 1
    fi
    if ! token_works "$token"; then
        log_error "Cloudflare rejected that token (${#token} characters; was it pasted twice?)"
        exit 1
    fi
    ( umask 077; printf '%s' "$token" > "$TOKEN_FILE" )
    log_success "Token saved to $TOKEN_FILE (mode 600)"
}

write_config() {
    local f
    for f in traefik.yml dynamic.yml; do
        sed "s|__STATE_DIR__|$STATE_DIR|g" "$SCRIPT_DIR/traefik/$f" > "$STATE_DIR/$f"
    done
    log_success "Config written to $STATE_DIR"
}

write_plist() {
    mkdir -p "$(dirname "$PLIST")"
    cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$TRAEFIK_BIN</string>
        <string>--configFile=$STATE_DIR/traefik.yml</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>CF_DNS_API_TOKEN_FILE</key><string>$TOKEN_FILE</string>
    </dict>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardOutPath</key><string>$STATE_DIR/logs/launchd.log</string>
    <key>StandardErrorPath</key><string>$STATE_DIR/logs/launchd.log</string>
</dict>
</plist>
PLIST_EOF
    plutil -lint -s "$PLIST"
}

main() {
    require_apple_silicon
    log_header "Traefik"

    mkdir -p "$STATE_DIR/acme" "$STATE_DIR/logs"
    chmod 700 "$STATE_DIR" "$STATE_DIR/acme"

    install_traefik
    install_token
    write_config
    write_plist
    reload_agent "$LABEL" "$PLIST"

    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        if curl -fsS --max-time 2 -o /dev/null http://127.0.0.1:8080/ping 2>/dev/null; then
            log_success "Traefik is up"
            log_info "Certificate: allow a minute, then run server/healthcheck.sh"
            log_info "Logs: $STATE_DIR/logs/traefik.log"
            return 0
        fi
        sleep 1
    done
    log_error "Traefik did not answer after ${i}s — see $STATE_DIR/logs/"
    exit 1
}

main "$@"
