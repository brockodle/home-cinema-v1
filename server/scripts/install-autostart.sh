#!/usr/bin/env bash
# Install systemd unit so Home Cinema starts on boot.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UNIT_NAME="homecinema-server.service"
SOURCE_UNIT="$REPO_ROOT/deploy/systemd/$UNIT_NAME"
RUN_USER="${SUDO_USER:-$USER}"
RUN_GROUP="$(id -gn "$RUN_USER")"

render_unit() {
  sed \
    -e "s|__REPO_ROOT__|$REPO_ROOT|g" \
    -e "s|__RUN_USER__|$RUN_USER|g" \
    -e "s|__RUN_GROUP__|$RUN_GROUP|g" \
    "$SOURCE_UNIT"
}

install_system_unit() {
  local dest="/etc/systemd/system/$UNIT_NAME"
  echo "Installing system unit to $dest (runs as $RUN_USER)..."
  render_unit | sudo tee "$dest" > /dev/null
  sudo systemctl daemon-reload
  sudo systemctl enable "$UNIT_NAME"
  sudo systemctl start "$UNIT_NAME"
  echo
  echo "Status: $(systemctl is-active "$UNIT_NAME")"
  echo "Boot:   $(systemctl is-enabled "$UNIT_NAME")"
}

install_user_unit() {
  local user_unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  local dest="$user_unit_dir/$UNIT_NAME"
  echo "Installing user unit to $dest..."
  mkdir -p "$user_unit_dir"
  render_unit | sed 's|WantedBy=multi-user.target|WantedBy=default.target|' > "$dest"
  systemctl --user daemon-reload
  systemctl --user enable "$UNIT_NAME"
  if [[ "$(loginctl show-user "$RUN_USER" -p Linger --value 2>/dev/null || echo no)" != "yes" ]]; then
    echo "Enabling systemd user linger for $RUN_USER..."
    sudo loginctl enable-linger "$RUN_USER"
  fi
  systemctl --user start "$UNIT_NAME"
  echo
  echo "Status: $(systemctl --user is-active "$UNIT_NAME")"
  echo "Boot:   $(systemctl --user is-enabled "$UNIT_NAME")"
  echo "Linger: $(loginctl show-user "$RUN_USER" -p Linger --value)"
}

if [[ "${1:-}" == "--user" ]]; then
  install_user_unit
elif sudo -n true 2>/dev/null; then
  install_system_unit
else
  echo "Passwordless sudo not available; attempting interactive sudo for system unit..."
  if sudo true; then
    install_system_unit
  else
    echo "System install failed; falling back to user unit (--user to skip this attempt)." >&2
    install_user_unit
  fi
fi

echo
echo "Useful commands:"
echo "  systemctl status $UNIT_NAME"
echo "  systemctl restart $UNIT_NAME"
echo "  journalctl -u $UNIT_NAME -f"
