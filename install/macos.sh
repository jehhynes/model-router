#!/usr/bin/env bash
# Installs and starts the model-router LaunchAgent for the current user.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
label="model-router"
domain="gui/$(id -u)"
plist="$HOME/Library/LaunchAgents/$label.plist"
output="$HOME/Library/Logs/$label.log"

# bootout returns before launchd has removed the agent, and bootstrap fails until it has.
stop_agent() {
  launchctl bootout "$domain/$label" 2>/dev/null || true
  for _ in {1..50}; do
    launchctl print "$domain/$label" >/dev/null 2>&1 || return 0
    sleep 0.2
  done
  echo "launchd did not remove the running $label agent." >&2
  exit 1
}

if [[ "${1:-}" == "--uninstall" ]]; then
  stop_agent
  rm -f "$plist"
  exit 0
fi

[[ -f "$repo/config.json" ]] || { echo "Create $repo/config.json from config.json.example first." >&2; exit 1; }
[[ -f "$repo/.env" ]] || { echo "Create $repo/.env from .env.example first." >&2; exit 1; }
node="$(command -v node)" || { echo "node is not on PATH." >&2; exit 1; }
nvm_dir="${NVM_DIR:-$HOME/.nvm}"

# These characters would need escaping in the plist.
for path in "$repo" "$node" "$nvm_dir" "$output"; do
  if [[ "$path" == *[\&\<\>]* || "$path" == *$'\n'* ]]; then
    echo "Paths with & < > or line breaks are not supported: $path" >&2
    exit 1
  fi
done

ports="$(plutil -extract listeners json -o - "$repo/config.json" | grep -oE '"port":[0-9]+' | cut -d: -f2)"

# Stopping the agent first lets a reinstall replace a running router.
stop_agent
for port in $ports; do
  if nc -z 127.0.0.1 "$port" 2>/dev/null; then
    echo "Another program listens on 127.0.0.1:$port. Stop it and run this again." >&2
    exit 1
  fi
done
mkdir -p "$(dirname "$plist")" "$(dirname "$output")"
cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$repo/install/run.sh</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>MODEL_ROUTER_NODE</key>
    <string>$node</string>
    <key>NVM_DIR</key>
    <string>$nvm_dir</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ThrottleInterval</key>
  <integer>5</integer>
  <key>StandardOutPath</key>
  <string>$output</string>
  <key>StandardErrorPath</key>
  <string>$output</string>
</dict>
</plist>
EOF
launchctl bootstrap "$domain" "$plist"

for port in $ports; do
  for attempt in {1..50}; do
    nc -z 127.0.0.1 "$port" 2>/dev/null && continue 2
    sleep 0.2
  done
  echo "The router does not listen on 127.0.0.1:$port. See $output and the router's log file." >&2
  exit 1
done
echo "Installed and started the $label LaunchAgent."
