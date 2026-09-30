#!/bin/sh

SEGMENT=Home
EXCLUDE=S2S
LOCK=/tmp/s2s-nat.lock
TAG=s2s-nat
HOOK_DIRS="/opt/etc/ndm/ifcreated.d /opt/etc/ndm/ifdestroyed.d /opt/etc/ndm/iflayerchanged.d"
HOOK_NAME=50-s2s-nat.sh

trap '[ -n "$locked" ] && rmdir "$LOCK"' EXIT

log() {
  logger -t "$TAG" "$1"
}

exits() {
  printf '%s\n' "$1" | awk -v ex="$EXCLUDE" '
    function flush() {
      if (name != "" && global && index(desc, ex) != 1) print name
      name = ""
    }
    /^interface / { flush(); name = $2; desc = ""; global = 0; next }
    /^[^ ]/ { flush(); next }
    name != "" && /^    description / { desc = substr($0, 17); gsub(/"/, "", desc); next }
    name != "" && /^    ip global/ { global = 1; next }
    END { flush() }
  '
}

statics() {
  printf '%s\n' "$1" | awk -v seg="$SEGMENT" '$1 == "ip" && $2 == "static" && $3 == seg && NF == 4 { print $4 }'
}

contains() {
  printf '%s\n' "$1" | grep -qx "$2"
}

apply() {
  cfg=$(ndmc -c "show running-config") || { log "cannot read running-config"; return 1; }
  want=$(exits "$cfg")
  have=$(statics "$cfg")
  changed=0

  if [ -z "$want" ]; then
    log "no internet exits found, nothing changed"
    return 1
  fi

  for iface in $want; do
    contains "$have" "$iface" && continue
    ndmc -c "ip static $SEGMENT $iface" >/dev/null && log "NAT on $iface" && changed=1
  done

  for iface in $have; do
    contains "$want" "$iface" && continue
    ndmc -c "no ip static $SEGMENT $iface" >/dev/null && log "NAT off $iface" && changed=1
  done

  if printf '%s\n' "$cfg" | grep -qx "ip nat $SEGMENT"; then
    ndmc -c "no ip nat $SEGMENT" >/dev/null && log "NAT limited to internet exits" && changed=1
  fi

  [ "$changed" = 1 ] && ndmc -c "system configuration save" >/dev/null
  return 0
}

lock() {
  mkdir "$LOCK" 2>/dev/null && locked=1
}

unlock() {
  rmdir "$LOCK" && locked=
}

installed() {
  for dir in $HOOK_DIRS; do
    [ -e "$dir/$HOOK_NAME" ] && return 0
  done
  return 1
}

run() {
  until lock; do sleep 1; done
  installed && apply
  unlock
}

install() {
  self=$(readlink -f "$0")
  for dir in $HOOK_DIRS; do
    mkdir -p "$dir"
    printf '#!/bin/sh\n\n%s hook\n' "$self" > "$dir/$HOOK_NAME"
    chmod +x "$dir/$HOOK_NAME"
  done
  log "hooks installed"
  run
}

uninstall() {
  for dir in $HOOK_DIRS; do
    rm -f "$dir/$HOOK_NAME"
  done
  log "hooks removed"
  until lock; do sleep 1; done
  cfg=$(ndmc -c "show running-config") || exit 1
  ndmc -c "ip nat $SEGMENT" >/dev/null || exit 1
  for iface in $(statics "$cfg"); do
    ndmc -c "no ip static $SEGMENT $iface" >/dev/null
  done
  ndmc -c "system configuration save" >/dev/null
  log "NAT restored for all interfaces"
}

case "$1" in
  hook) (sleep 5; "$0" run) >/dev/null 2>&1 & ;;
  run) run ;;
  show) cfg=$(ndmc -c "show running-config") && exits "$cfg" ;;
  install) install ;;
  uninstall) uninstall ;;
  *) echo "usage: $0 install|uninstall|run|show" >&2; exit 2 ;;
esac
