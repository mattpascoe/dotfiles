#!/usr/bin/env bash
# Rex terminal multiplexer with persistent sessions

PKG_NAME=rex
REX_INSTALL_URL="https://pkgs.superlogical.com/rex/install.sh"

case "$ID" in
  macos*)
    # shellcheck disable=SC2086
    $PLATFORM_INSTALLER_BIN install $INSTALLER_OPTS "${PKG_NAME}-app" 2>&1|sed '/^To reinstall/,$d'
    link_file ".config/$PKG_NAME"
    ;;
  *)
    if [[ "$PLATFORM" == "Linux" ]]; then
      # The installer adds the Rex package repo (apt on Debian/Ubuntu) and installs rex.
      # It calls sudo itself and supports a dry run. Running it again upgrades Rex.
      REX_INSTALL_OPTS=()
      [[ "$DRY_RUN" == true ]] && REX_INSTALL_OPTS+=(--dry-run)
      curl -fsSL "$REX_INSTALL_URL" | sh -s -- "${REX_INSTALL_OPTS[@]}"
      link_file ".config/$PKG_NAME"
    else
      msg "${RED}-!- Install not supported."
    fi
    ;;
esac

msg "${BLU}Install complete."
