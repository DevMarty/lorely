#!/usr/bin/env bash
set -euo pipefail

S2S_MANAGER_VERSION="1.0.0"

# Amnezia S2S Manager v1.0.0 — Networks + Peers architecture
# Networks: router peers with a LAN behind them, VPN IP 10.200.1.2-10.200.1.100.
# Peers: standalone AWG clients, VPN IP 10.200.1.101-10.200.1.254.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="${S2S_BASE_DIR:-$SCRIPT_DIR}"
AWG_DIR="$BASE_DIR/awg"
AWG_CONF="$AWG_DIR/awg0.conf"
NETWORKS_DIR="$BASE_DIR/networks"
PEERS_DIR="$BASE_DIR/peers"
MANAGER_CONF="$BASE_DIR/s2s-manager.conf"
DEFAULT_S2S_CONTAINER="amnezia-s2s"

umask 077
mkdir -p "$AWG_DIR" "$NETWORKS_DIR" "$PEERS_DIR"

if command -v locale >/dev/null 2>&1; then
  _loc="$(locale -a 2>/dev/null | awk 'tolower($0)=="c.utf8" || tolower($0)=="c.utf-8" {print; exit}')"
  [[ -n "${_loc:-}" ]] && export LC_ALL="$_loc"
  unset _loc
fi

NAV_MAIN=0

pause(){ echo; read -r -p "Нажмите Enter..." _ || true; }
clear_screen(){ clear 2>/dev/null || printf '\033[2J\033[H'; }
die(){ echo "ERROR: $*" >&2; return 1; }
yesno(){ local a=""; read -r -p "$1 [y/N]: " a || true; [[ "$a" =~ ^[YyДд]$ ]]; }
trim(){ local s="$*"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

ini_get(){
  local section="$1" key="$2" file="${3:-$MANAGER_CONF}"
  [[ -f "$file" ]] || return 0
  awk -v S="$section" -v K="$key" '
    function t(x){gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", x); return x}
    /^[ \t]*\[/ {x=$0; sub(/^[ \t]*\[/,"",x); sub(/\][ \t]*$/,"",x); sec=t(x); next}
    sec==S {p=index($0,"="); if(p){k=t(substr($0,1,p-1)); if(k==K){print t(substr($0,p+1)); exit}}}
  ' "$file"
}

ini_set(){
  local section="$1" key="$2" value="$3" file="${4:-$MANAGER_CONF}" tmp
  touch "$file"; chmod 600 "$file"
  tmp="$(mktemp "${file}.edit.XXXXXX")"
  awk -v S="$section" -v K="$key" -v V="$value" '
    function t(x){gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", x); return x}
    BEGIN{sec=""; found=0; done=0}
    /^[ \t]*\[/ {
      if(sec==S && !done){print K " = " V; done=1}
      x=$0; sub(/^[ \t]*\[/,"",x); sub(/\][ \t]*$/,"",x); sec=t(x)
      if(sec==S) found=1
      print; next
    }
    sec==S {
      p=index($0,"=")
      if(p && t(substr($0,1,p-1))==K){if(!done) print K " = " V; done=1; next}
    }
    {print}
    END{
      if(found && !done) print K " = " V
      if(!found){print ""; print "[" S "]"; print K " = " V}
    }
  ' "$file" > "$tmp"
  chmod 600 "$tmp"; mv "$tmp" "$file"
}

ini_delete_key(){
  local section="$1" key="$2" file="${3:-$MANAGER_CONF}" tmp
  [[ -f "$file" ]] || return 0
  tmp="$(mktemp "${file}.edit.XXXXXX")"
  awk -v S="$section" -v K="$key" '
    function t(x){gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", x); return x}
    /^[ \t]*\[/ {x=$0; sub(/^[ \t]*\[/,"",x); sub(/\][ \t]*$/,"",x); sec=t(x); print; next}
    sec==S {p=index($0,"="); if(p && t(substr($0,1,p-1))==K) next}
    {print}
  ' "$file" > "$tmp"
  chmod 600 "$tmp"; mv "$tmp" "$file"
}

ini_delete_section(){
  local section="$1" tmp
  tmp="$(mktemp "${MANAGER_CONF}.edit.XXXXXX")"
  awk -v S="$section" '
    function t(x){gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", x); return x}
    /^[ \t]*\[/ {x=$0; sub(/^[ \t]*\[/,"",x); sub(/\][ \t]*$/,"",x); sec=t(x); skip=(sec==S)}
    !skip{print}
  ' "$MANAGER_CONF" > "$tmp"
  chmod 600 "$tmp"; mv "$tmp" "$MANAGER_CONF"
}

network_ids(){ awk '/^[ \t]*\[network:[0-9]+\][ \t]*$/{x=$0; sub(/^[ \t]*\[network:/,"",x); sub(/\][ \t]*$/,"",x); print x}' "$MANAGER_CONF" | sort -n; }
peer_ids(){ awk '/^[ \t]*\[peer:[0-9]+\][ \t]*$/{x=$0; sub(/^[ \t]*\[peer:/,"",x); sub(/\][ \t]*$/,"",x); print x}' "$MANAGER_CONF" | sort -n; }
network_get(){ ini_get "network:$1" "$2"; }
network_set(){ ini_set "network:$1" "$2" "$3"; }
peer_get(){ ini_get "peer:$1" "$2"; }
peer_set(){ ini_set "peer:$1" "$2" "$3"; }
network_file(){ echo "$NETWORKS_DIR/network-$1.conf"; }
peer_file(){ echo "$PEERS_DIR/peer-$1.conf"; }

get_param(){ local key="$1" file="$2"; sed -n "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*//p" "$file" | head -n1; }

s2s_container(){ local c; c="$(ini_get server container)"; echo "${c:-$DEFAULT_S2S_CONTAINER}"; }
awg_container(){
  local c
  c="$(s2s_container)"
  docker ps --format '{{.Names}}' | grep -qx "$c" || { die "контейнер $c не запущен"; return 1; }
  docker exec "$c" sh -lc 'command -v awg >/dev/null 2>&1' >/dev/null 2>&1 || { die "в контейнере $c не найдена команда awg"; return 1; }
  echo "$c"
}
awg_exec(){ local c; c="$(awg_container)" || return 1; docker exec "$c" awg "$@"; }
awg_pubkey(){ local c; c="$(awg_container)" || return 1; printf '%s\n' "$1" | docker exec -i "$c" awg pubkey; }
server_public_key(){ awg_pubkey "$(ini_get awg private_key)"; }
endpoint_value(){ printf '%s:%s' "$(ini_get server endpoint_host)" "$(ini_get server listen_port)"; }

AWG_KEYS=(jc jmin jmax s1 s2 s3 s4 h1 h2 h3 h4 header_protection_key content_padding_addition rekey_after_time rekey_timeout reject_after_time keepalive_timeout max_handshake_attempts random_trailers disable_cookies)
AWG_EDIT_KEYS=(jc jmin jmax s1 s2 s3 s4 h1 h2 h3 h4 content_padding_addition rekey_after_time rekey_timeout reject_after_time keepalive_timeout max_handshake_attempts random_trailers disable_cookies)
awg_name(){
  case "$1" in
    jc) echo Jc;; jmin) echo Jmin;; jmax) echo Jmax;; s1) echo S1;; s2) echo S2;; s3) echo S3;; s4) echo S4;;
    h1) echo H1;; h2) echo H2;; h3) echo H3;; h4) echo H4;; header_protection_key) echo HeaderProtectionKey;;
    content_padding_addition) echo ContentPaddingAddition;; rekey_after_time) echo RekeyAfterTime;; rekey_timeout) echo RekeyTimeout;;
    reject_after_time) echo RejectAfterTime;; keepalive_timeout) echo KeepaliveTimeout;; max_handshake_attempts) echo MaxHandshakeAttempts;;
    random_trailers) echo RandomTrailers;; disable_cookies) echo DisableCookies;;
  esac
}

valid_ipv4(){
  local ip="$1" a b c d x
  IFS=. read -r a b c d x <<< "$ip"
  [[ -z "${x:-}" && -n "${a:-}" && -n "${b:-}" && -n "${c:-}" && -n "${d:-}" ]] || return 1
  for x in "$a" "$b" "$c" "$d"; do [[ "$x" =~ ^[0-9]+$ ]] && ((10#$x >= 0 && 10#$x <= 255)) || return 1; done
}
valid_cidr(){
  local v="$1" ip mask
  [[ "$v" == */* ]] || return 1
  ip="${v%/*}"; mask="${v#*/}"
  valid_ipv4 "$ip" && [[ "$mask" =~ ^[0-9]+$ ]] && ((10#$mask >= 1 && 10#$mask <= 32))
}
transport_network(){ ini_get server transport_network; }
transport_prefix(){ local n; n="$(transport_network)"; echo "${n%.*/*}"; }
transport_mask(){ local n; n="$(transport_network)"; echo "${n#*/}"; }
ip_octet(){ echo "${1##*.}"; }
valid_transport_ip(){ local ip="$1"; valid_ipv4 "$ip" && [[ "$ip" == "$(transport_prefix)."* ]]; }
valid_network_ip(){ local ip="$1" o; valid_transport_ip "$ip" || return 1; o="$(ip_octet "$ip")"; ((10#$o >= 2 && 10#$o <= 100)); }
valid_peer_ip(){ local ip="$1" o; valid_transport_ip "$ip" || return 1; o="$(ip_octet "$ip")"; ((10#$o >= 101 && 10#$o <= 254)); }

ip_used(){
  local target="$1" id
  [[ "$(ini_get server server_ip)" == "$target" ]] && return 0
  while IFS= read -r id; do [[ "$(network_get "$id" ip)" == "$target" ]] && return 0; done < <(network_ids)
  while IFS= read -r id; do [[ "$(peer_get "$id" ip)" == "$target" ]] && return 0; done < <(peer_ids)
  return 1
}
lan_used(){ local target="$1" skip="${2:-}" id; while IFS= read -r id; do [[ "$id" == "$skip" ]] && continue; [[ "$(network_get "$id" lan)" == "$target" ]] && return 0; done < <(network_ids); return 1; }

all_lans(){ local id lan; while IFS= read -r id; do lan="$(network_get "$id" lan)"; [[ -n "$lan" ]] && printf '%s|%s\n' "$id" "$lan"; done < <(network_ids); }
client_allowed_ips(){
  local kind="$1" own_id="${2:-}" out id lan
  out="$(transport_network)"
  while IFS='|' read -r id lan; do [[ "$kind" == network && "$id" == "$own_id" ]] && continue; out+=", $lan"; done < <(all_lans)
  echo "$out"
}

write_client_conf(){
  local kind="$1" id="$2" priv="$3" psk="$4" file ip k v keepalive
  if [[ "$kind" == network ]]; then file="$(network_file "$id")"; ip="$(network_get "$id" ip)"; else file="$(peer_file "$id")"; ip="$(peer_get "$id" ip)"; fi
  mkdir -p "$(dirname "$file")"
  {
    echo "[Interface]"
    echo "Address = $ip/$(transport_mask)"
    echo "PrivateKey = $priv"
    for k in "${AWG_KEYS[@]}"; do v="$(ini_get awg "$k")"; [[ -n "$v" ]] && echo "$(awg_name "$k") = $v"; done
    echo
    echo "[Peer]"
    echo "PublicKey = $(server_public_key)"
    echo "PresharedKey = $psk"
    echo "Endpoint = $(endpoint_value)"
    echo "AllowedIPs = $(client_allowed_ips "$kind" "$id")"
    keepalive="$(ini_get awg persistent_keepalive)"; [[ -n "$keepalive" ]] || keepalive=25
    echo "PersistentKeepalive = $keepalive"
  } > "$file"
  chmod 600 "$file"
}

create_client_conf(){
  local kind="$1" id="$2" file
  [[ "$kind" == network ]] && file="$(network_file "$id")" || file="$(peer_file "$id")"
  [[ -f "$file" ]] && { echo "Конфигурация уже создана."; return 0; }
  write_client_conf "$kind" "$id" "$(awg_exec genkey)" "$(awg_exec genpsk)"
}
sync_client(){
  local kind="$1" id="$2" file priv psk
  [[ "$kind" == network ]] && file="$(network_file "$id")" || file="$(peer_file "$id")"
  [[ -f "$file" ]] || return 0
  priv="$(get_param PrivateKey "$file")"; psk="$(get_param PresharedKey "$file")"
  [[ -n "$priv" && -n "$psk" ]] || { die "не удалось прочитать ключи из $file"; return 1; }
  write_client_conf "$kind" "$id" "$priv" "$psk"
}
sync_all_clients(){ local id; while IFS= read -r id; do sync_client network "$id"; done < <(network_ids); while IFS= read -r id; do sync_client peer "$id"; done < <(peer_ids); }

validate_model(){
  local id ip lan desc seen_ips="|$(ini_get server server_ip)|" seen_lans="|" o
  [[ "$(transport_mask)" == 24 ]] || { die "эта версия менеджера требует transport_network /24"; return 1; }
  while IFS= read -r id; do
    ip="$(network_get "$id" ip)"; lan="$(network_get "$id" lan)"; desc="$(network_get "$id" description)"
    valid_network_ip "$ip" || { die "network:$id имеет недопустимый VPN IP: $ip"; return 1; }
    o="$(ip_octet "$ip")"; [[ "$id" == "$o" ]] || { die "network:$id не соответствует IP $ip"; return 1; }
    valid_cidr "$lan" || { die "network:$id имеет некорректный LAN: $lan"; return 1; }
    [[ -n "$desc" ]] || { die "network:$id не имеет обязательного description"; return 1; }
    [[ "$seen_ips" != *"|$ip|"* ]] || { die "дублируется VPN IP $ip"; return 1; }; seen_ips+="$ip|"
    [[ "$seen_lans" != *"|$lan|"* ]] || { die "дублируется LAN $lan"; return 1; }; seen_lans+="$lan|"
  done < <(network_ids)
  while IFS= read -r id; do
    ip="$(peer_get "$id" ip)"; desc="$(peer_get "$id" description)"
    valid_peer_ip "$ip" || { die "peer:$id имеет недопустимый VPN IP: $ip"; return 1; }
    o="$(ip_octet "$ip")"; [[ "$id" == "$o" ]] || { die "peer:$id не соответствует IP $ip"; return 1; }
    [[ -n "$desc" ]] || { die "peer:$id не имеет обязательного description"; return 1; }
    [[ "$seen_ips" != *"|$ip|"* ]] || { die "дублируется VPN IP $ip"; return 1; }; seen_ips+="$ip|"
  done < <(peer_ids)
}

build_server_conf(){
  local out="$1" k v id file priv psk ip lan
  validate_model || return 1
  {
    echo "[Interface]"
    echo "PrivateKey = $(ini_get awg private_key)"
    echo "Address = $(ini_get server server_ip)/$(transport_mask)"
    echo "ListenPort = $(ini_get server listen_port)"
    for k in "${AWG_KEYS[@]}"; do v="$(ini_get awg "$k")"; [[ -n "$v" ]] && echo "$(awg_name "$k") = $v"; done
  } > "$out"
  while IFS= read -r id; do
    [[ "$(network_get "$id" enabled)" == yes ]] || continue
    file="$(network_file "$id")"; [[ -f "$file" ]] || { die "network-$id включена, но нет $file"; return 1; }
    priv="$(get_param PrivateKey "$file")"; psk="$(get_param PresharedKey "$file")"; ip="$(network_get "$id" ip)"; lan="$(network_get "$id" lan)"
    { echo; echo "[Peer]"; echo "PublicKey = $(awg_pubkey "$priv")"; echo "PresharedKey = $psk"; echo "AllowedIPs = $ip/32, $lan"; } >> "$out"
  done < <(network_ids)
  while IFS= read -r id; do
    [[ "$(peer_get "$id" enabled)" == yes ]] || continue
    file="$(peer_file "$id")"; [[ -f "$file" ]] || { die "peer-$id включён, но нет $file"; return 1; }
    priv="$(get_param PrivateKey "$file")"; psk="$(get_param PresharedKey "$file")"; ip="$(peer_get "$id" ip)"
    { echo; echo "[Peer]"; echo "PublicKey = $(awg_pubkey "$priv")"; echo "PresharedKey = $psk"; echo "AllowedIPs = $ip/32"; } >> "$out"
  done < <(peer_ids)
  chmod 600 "$out"
}

persistent_backup(){ local b="${AWG_CONF}.bak-$(date +%Y%m%d-%H%M%S)"; [[ -e "$b" ]] && b="${b}-$$"; cp "$AWG_CONF" "$b"; chmod 600 "$b"; echo "$b"; }
apply_server(){
  local critical="${1:-no}" old new b="" c
  old="$(mktemp /tmp/s2s-awg0.rollback.XXXXXX)"; cp "$AWG_CONF" "$old"
  new="$(mktemp "${AWG_CONF}.new.XXXXXX")"
  if ! build_server_conf "$new"; then rm -f "$old" "$new"; return 1; fi
  [[ "$critical" == yes ]] && { b="$(persistent_backup)"; echo "Сохранён: $b"; }
  mv "$new" "$AWG_CONF"; c="$(s2s_container)"
  if docker restart "$c" >/dev/null && sleep 1 && docker exec "$c" awg show awg0 >/dev/null 2>&1; then rm -f "$old"; echo "Применено."; return 0; fi
  echo "Ошибка. Возвращаю предыдущий awg0.conf..." >&2; cp "$old" "$AWG_CONF"; rm -f "$old"; docker restart "$c" >/dev/null || true; return 1
}

extract_endpoint(){
  { find "$NETWORKS_DIR" "$PEERS_DIR" -type f -name '*.conf' -print0 2>/dev/null || true; } |
    xargs -0 -r grep -h '^[[:space:]]*Endpoint[[:space:]]*=' 2>/dev/null | head -n1 | sed 's/^[^=]*=[[:space:]]*//' || true
}

new_manager_from_awg(){
  local endpoint endpoint_host addr k v
  endpoint="$(extract_endpoint)"
  endpoint_host="${endpoint%:*}"
  [[ "$endpoint_host" == "$endpoint" ]] && endpoint_host=""
  while [[ -z "$endpoint_host" ]]; do
    read -r -p "Endpoint host S2S (IP или DNS, без порта): " endpoint_host || true
    endpoint_host="$(trim "$endpoint_host")"
    [[ -n "$endpoint_host" && "$endpoint_host" != *:* && "$endpoint_host" != *[[:space:]]* ]] || { echo "Введите IP или DNS-имя без порта."; endpoint_host=""; }
  done
  addr="$(get_param Address "$AWG_CONF")"
  {
    echo "[server]"; echo "container = $DEFAULT_S2S_CONTAINER"; echo "endpoint_host = $endpoint_host"
    echo "transport_network = 10.200.1.0/24"; echo "server_ip = ${addr%%/*}"; echo "listen_port = $(get_param ListenPort "$AWG_CONF")"
    echo; echo "[awg]"; echo "private_key = $(get_param PrivateKey "$AWG_CONF")"
    for k in "${AWG_KEYS[@]}"; do v="$(get_param "$(awg_name "$k")" "$AWG_CONF")"; [[ -n "$v" ]] && echo "$k = $v"; done
    echo "persistent_keepalive = 25"
  } > "$MANAGER_CONF"
  chmod 600 "$MANAGER_CONF"
}

normalize_schema(){
  local old_endpoint old_keepalive host
  old_endpoint="$(ini_get server endpoint)"
  if [[ -z "$(ini_get server endpoint_host)" && -n "$old_endpoint" ]]; then
    host="${old_endpoint%:*}"
    [[ "$host" != "$old_endpoint" ]] && ini_set server endpoint_host "$host"
  fi
  old_keepalive="$(ini_get server persistent_keepalive)"
  if [[ -z "$(ini_get awg persistent_keepalive)" ]]; then
    ini_set awg persistent_keepalive "${old_keepalive:-25}"
  fi
  ini_delete_key server endpoint
  ini_delete_key server key_container
  ini_delete_key server persistent_keepalive
}

ensure_init(){
  [[ -f "$AWG_CONF" ]] || { die "не найден $AWG_CONF"; exit 1; }
  if [[ ! -f "$MANAGER_CONF" ]]; then
    echo "Первый запуск: создаю s2s-manager.conf"
    new_manager_from_awg
  fi
  if grep -Eq '^[[:space:]]*\[(owner|router|segment):' "$MANAGER_CONF"; then
    die "обнаружен неподдерживаемый старый формат s2s-manager.conf"
    exit 1
  fi
  normalize_schema
  [[ -n "$(ini_get server endpoint_host)" ]] || { die "в [server] отсутствует endpoint_host"; exit 1; }
  [[ -n "$(ini_get server listen_port)" ]] || { die "в [server] отсутствует listen_port"; exit 1; }
  validate_model || exit 1
}

# Печать таблиц с учётом ширины UTF-8 символов.
# Bash ${#str} при UTF-8 locale считает символы, а не байты.
pad_cell(){
  local text="$1" width="$2" len
  len=${#text}
  if (( len > width )); then
    if (( width > 1 )); then text="${text:0:$((width-1))}…"; else text="${text:0:width}"; fi
    len=${#text}
  fi
  printf '%s' "$text"
  (( width > len )) && printf '%*s' "$((width-len))" ''
}

table_row(){
  local widths="$1"; shift
  local -a ws cells
  IFS=',' read -r -a ws <<< "$widths"
  cells=("$@")
  local i
  for ((i=0; i<${#ws[@]}; i++)); do
    pad_cell "${cells[$i]:-}" "${ws[$i]}"
    (( i + 1 < ${#ws[@]} )) && printf '  '
  done
  printf '\n'
}

table_sep(){
  local widths="$1" w i
  local -a ws
  IFS=',' read -r -a ws <<< "$widths"
  for ((i=0; i<${#ws[@]}; i++)); do
    w="${ws[$i]}"; printf '%*s' "$w" '' | tr ' ' '-'
    (( i + 1 < ${#ws[@]} )) && printf '  '
  done
  printf '\n'
}
print_networks(){
  local id state cfg f i=1 widths='3,15,18,34,10,8'
  table_row "$widths" "N" "VPN IP" "LAN" "DESCRIPTION" "CONFIG" "STATE"
  table_sep "$widths"
  while IFS= read -r id; do
    f="$(network_file "$id")"; cfg=нет; [[ -f "$f" ]] && cfg=создан
    state=OFF; [[ "$(network_get "$id" enabled)" == yes ]] && state=ON
    table_row "$widths" "$i" "$(network_get "$id" ip)" "$(network_get "$id" lan)" "$(network_get "$id" description)" "$cfg" "$state"
    i=$((i+1))
  done < <(network_ids)
}

print_peers(){
  local id state cfg f i=1 widths='3,15,40,10,8'
  table_row "$widths" "N" "VPN IP" "DESCRIPTION" "CONFIG" "STATE"
  table_sep "$widths"
  while IFS= read -r id; do
    f="$(peer_file "$id")"; cfg=нет; [[ -f "$f" ]] && cfg=создан
    state=OFF; [[ "$(peer_get "$id" enabled)" == yes ]] && state=ON
    table_row "$widths" "$i" "$(peer_get "$id" ip)" "$(peer_get "$id" description)" "$cfg" "$state"
    i=$((i+1))
  done < <(peer_ids)
}
show_status(){
  clear_screen; echo "========================================"; echo "              Статус сети"; echo "========================================"; echo
  echo "СЕТИ"; print_networks; echo; echo "PEERS"; print_peers; echo
  echo "Server:   $(ini_get server server_ip):$(ini_get server listen_port)"; echo "Endpoint: $(endpoint_value)"
  pause
}

choose_network(){
  local arr=() id n
  while IFS= read -r id; do arr+=("$id"); done < <(network_ids)
  clear_screen >&2; echo "========================================" >&2; echo "                 Сети" >&2; echo "========================================" >&2; echo >&2; print_networks >&2; echo >&2
  echo "A) Добавить сеть" >&2; echo >&2; echo "0) Назад" >&2; echo "99) Главное меню" >&2; echo >&2
  read -r -p "Выбор: " n || n=""; n="$(trim "$n")"
  [[ -z "$n" ]] && { echo "__INVALID__"; return 0; }; [[ "$n" == 0 ]] && { echo "__BACK__"; return 0; }; [[ "$n" == 99 ]] && { echo "__MAIN__"; return 0; }; [[ "$n" =~ ^[AaАа]$ ]] && { echo "__ADD__"; return 0; }
  [[ "$n" =~ ^[0-9]+$ ]] && ((n>=1 && n<=${#arr[@]})) || { echo "__INVALID__"; return 0; }; echo "${arr[$((n-1))]}"
}

choose_peer(){
  local arr=() id n
  while IFS= read -r id; do arr+=("$id"); done < <(peer_ids)
  clear_screen >&2; echo "========================================" >&2; echo "                 Peers" >&2; echo "========================================" >&2; echo >&2; print_peers >&2; echo >&2
  echo "A) Добавить peer" >&2; echo >&2; echo "0) Назад" >&2; echo "99) Главное меню" >&2; echo >&2
  read -r -p "Выбор: " n || n=""; n="$(trim "$n")"
  [[ -z "$n" ]] && { echo "__INVALID__"; return 0; }; [[ "$n" == 0 ]] && { echo "__BACK__"; return 0; }; [[ "$n" == 99 ]] && { echo "__MAIN__"; return 0; }; [[ "$n" =~ ^[AaАа]$ ]] && { echo "__ADD__"; return 0; }
  [[ "$n" =~ ^[0-9]+$ ]] && ((n>=1 && n<=${#arr[@]})) || { echo "__INVALID__"; return 0; }; echo "${arr[$((n-1))]}"
}

show_config(){
  local kind="$1" id="$2" file title
  [[ "$kind" == network ]] && { file="$(network_file "$id")"; title="Сеть $(network_get "$id" ip)"; } || { file="$(peer_file "$id")"; title="Peer $(peer_get "$id" ip)"; }
  clear_screen; echo "========================================"; echo "        Конфигурация: $title"; echo "========================================"; echo
  if [[ -f "$file" ]]; then cat "$file"; else echo "Конфигурация ещё не создана."; fi
  echo; echo "ВНИМАНИЕ: здесь показаны секретные ключи. Не публикуйте этот конфиг."; pause
}

required_description(){
  local d=""
  while true; do
    read -r -p "Описание (обязательно, 0 — отмена): " d || d=""
    d="$(trim "$d")"
    [[ "$d" == 0 ]] && return 1
    [[ -n "$d" ]] && { printf '%s' "$d"; return 0; }
    echo "Описание не может быть пустым." >&2
  done
}

add_network(){
  local ip id lan desc snap
  clear_screen; echo "========================================"; echo "              Добавить сеть"; echo "========================================"; echo
  read -r -p "VPN IP сети [$(transport_prefix).2-$(transport_prefix).100] (Enter — отмена): " ip || ip=""; ip="$(trim "$ip")"; [[ -n "$ip" ]] || return 0
  valid_network_ip "$ip" || { echo "Нужно ввести полный IPv4-адрес из диапазона $(transport_prefix).2-$(transport_prefix).100."; pause; return 0; }
  ip_used "$ip" && { echo "VPN IP уже используется."; pause; return 0; }; id="$(ip_octet "$ip")"
  read -r -p "LAN сети (например 10.20.10.0/24, Enter — отмена): " lan || lan=""; lan="$(trim "$lan")"; [[ -n "$lan" ]] || return 0
  valid_cidr "$lan" || { echo "Некорректный LAN CIDR."; pause; return 0; }; lan_used "$lan" && { echo "Такой LAN уже используется другой сетью."; pause; return 0; }
  desc="$(required_description)" || return 0
  local snap
  snap="$(mktemp -d)"; cp "$MANAGER_CONF" "$snap/manager"; cp -a "$NETWORKS_DIR" "$snap/networks"; cp -a "$PEERS_DIR" "$snap/peers"
  network_set "$id" ip "$ip"; network_set "$id" lan "$lan"; network_set "$id" description "$desc"; network_set "$id" enabled no
  if create_client_conf network "$id" && sync_all_clients; then rm -rf "$snap"; echo; echo "Сеть создана в состоянии OFF. Конфигурация готова к установке."; else cp "$snap/manager" "$MANAGER_CONF"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$snap/networks" "$NETWORKS_DIR"; mv "$snap/peers" "$PEERS_DIR"; rm -rf "$snap"; echo "Ошибка. Создание отменено."; fi
  pause
}

add_peer(){
  local ip id desc
  clear_screen; echo "========================================"; echo "              Добавить peer"; echo "========================================"; echo
  read -r -p "VPN IP peer [$(transport_prefix).101-$(transport_prefix).254] (Enter — отмена): " ip || ip=""; ip="$(trim "$ip")"; [[ -n "$ip" ]] || return 0
  valid_peer_ip "$ip" || { echo "Нужно ввести полный IPv4-адрес из диапазона $(transport_prefix).101-$(transport_prefix).254."; pause; return 0; }
  ip_used "$ip" && { echo "VPN IP уже используется."; pause; return 0; }; id="$(ip_octet "$ip")"
  desc="$(required_description)" || return 0
  peer_set "$id" ip "$ip"; peer_set "$id" description "$desc"; peer_set "$id" enabled no
  if create_client_conf peer "$id"; then echo; echo "Peer создан в состоянии OFF. Конфигурация готова к установке."; else ini_delete_section "peer:$id"; rm -f "$(peer_file "$id")"; echo "Ошибка. Создание отменено."; fi
  pause
}

edit_description(){ local kind="$1" id="$2" old new; clear_screen; echo "========================================"; echo "          Изменить описание"; echo "========================================"; echo; [[ "$kind" == network ]] && old="$(network_get "$id" description)" || old="$(peer_get "$id" description)"; echo "Текущее: $old"; echo; read -r -p "Новое описание (обязательно, Enter — отмена): " new || new=""; new="$(trim "$new")"; [[ -n "$new" ]] || return 0; [[ "$kind" == network ]] && network_set "$id" description "$new" || peer_set "$id" description "$new"; echo "Описание изменено. Ключи и конфигурация VPN не менялись."; pause; }

edit_network_lan(){
  local id="$1" old new snap
  clear_screen; echo "========================================"; echo "             Изменить LAN"; echo "========================================"; echo; old="$(network_get "$id" lan)"; echo "Текущий LAN: $old"; echo; read -r -p "Новый LAN CIDR (Enter — отмена): " new || new=""; new="$(trim "$new")"; [[ -n "$new" ]] || return 0
  valid_cidr "$new" || { echo "Некорректный LAN CIDR."; pause; return 0; }; lan_used "$new" "$id" && { echo "Такой LAN уже используется другой сетью."; pause; return 0; }
  snap="$(mktemp -d)"; cp "$MANAGER_CONF" "$snap/manager"; cp -a "$NETWORKS_DIR" "$snap/networks"; cp -a "$PEERS_DIR" "$snap/peers"
  network_set "$id" lan "$new"
  if sync_all_clients && apply_server no; then rm -rf "$snap"; echo "LAN изменён. Сохранённые клиентские конфигурации обновлены."; else cp "$snap/manager" "$MANAGER_CONF"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$snap/networks" "$NETWORKS_DIR"; mv "$snap/peers" "$PEERS_DIR"; rm -rf "$snap"; echo "Ошибка. Изменение отменено."; fi
  pause
}

set_enabled(){
  local kind="$1" id="$2" want="$3" old file
  [[ "$kind" == network ]] && { old="$(network_get "$id" enabled)"; file="$(network_file "$id")"; } || { old="$(peer_get "$id" enabled)"; file="$(peer_file "$id")"; }
  if [[ "$want" == yes && ! -f "$file" ]]; then echo "Сначала нужно создать конфигурацию."; pause; return 0; fi
  [[ "$kind" == network ]] && network_set "$id" enabled "$want" || peer_set "$id" enabled "$want"
  if apply_server no; then :; else [[ "$kind" == network ]] && network_set "$id" enabled "$old" || peer_set "$id" enabled "$old"; echo "Изменение отменено."; pause; fi
}

rotate_client_keys(){
  local kind="$1" id="$2" file backup old
  [[ "$kind" == network ]] && file="$(network_file "$id")" || file="$(peer_file "$id")"
  clear_screen; echo "========================================"; echo "          Сменить ключи клиента"; echo "========================================"; echo; echo "После смены ключей конфигурацию нужно заново установить на устройстве."; echo
  yesno "Продолжить" || return 0
  [[ -f "$file" ]] || { echo "Конфигурация ещё не создана."; pause; return 0; }
  backup="$(persistent_backup)"; echo "Сохранён: $backup"; old="$(mktemp)"; cp "$file" "$old"
  if write_client_conf "$kind" "$id" "$(awg_exec genkey)" "$(awg_exec genpsk)" && apply_server no; then rm -f "$old"; echo "Ключи изменены."; else cp "$old" "$file"; rm -f "$old"; cp "$backup" "$AWG_CONF"; docker restart "$(s2s_container)" >/dev/null || true; echo "Ошибка. Выполнен откат."; fi
  pause
}

delete_network(){
  local id="$1" snap
  clear_screen; echo "========================================"; echo "              Удалить сеть"; echo "========================================"; echo; echo "$(network_get "$id" ip)  $(network_get "$id" lan)  $(network_get "$id" description)"; echo
  yesno "Удалить сеть и её конфигурацию" || return 0
  snap="$(mktemp -d)"; cp "$MANAGER_CONF" "$snap/manager"; cp -a "$NETWORKS_DIR" "$snap/networks"; cp -a "$PEERS_DIR" "$snap/peers"
  ini_delete_section "network:$id"; rm -f "$(network_file "$id")"
  if sync_all_clients && apply_server no; then rm -rf "$snap"; echo "Сеть удалена."; else cp "$snap/manager" "$MANAGER_CONF"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$snap/networks" "$NETWORKS_DIR"; mv "$snap/peers" "$PEERS_DIR"; rm -rf "$snap"; echo "Ошибка. Удаление отменено."; fi
  pause
}

delete_peer(){
  local id="$1" snap
  clear_screen; echo "========================================"; echo "              Удалить peer"; echo "========================================"; echo; echo "$(peer_get "$id" ip)  $(peer_get "$id" description)"; echo
  yesno "Удалить peer и его конфигурацию" || return 0
  snap="$(mktemp -d)"; cp "$MANAGER_CONF" "$snap/manager"; cp -a "$PEERS_DIR" "$snap/peers"
  ini_delete_section "peer:$id"; rm -f "$(peer_file "$id")"
  if apply_server no; then rm -rf "$snap"; echo "Peer удалён."; else cp "$snap/manager" "$MANAGER_CONF"; rm -rf "$PEERS_DIR"; mv "$snap/peers" "$PEERS_DIR"; rm -rf "$snap"; echo "Ошибка. Удаление отменено."; fi
  pause
}

network_menu(){
  local id="$1" c state cfg
  while true; do
    clear_screen; state=OFF; [[ "$(network_get "$id" enabled)" == yes ]] && state=ON; cfg=нет; [[ -f "$(network_file "$id")" ]] && cfg=создан
    echo "========================================"; echo "                 Сеть"; echo "========================================"; echo
    echo "VPN IP:       $(network_get "$id" ip)"; echo "LAN:          $(network_get "$id" lan)"; echo "Описание:     $(network_get "$id" description)"; echo "Конфиг:       $cfg"; echo "Состояние:    $state"; echo
    echo "1) Показать конфигурацию"; echo "2) Создать конфигурацию"; echo "3) Включить"; echo "4) Выключить"; echo "5) Изменить описание"; echo "6) Изменить LAN"; echo "7) Сменить ключи"; echo "8) Удалить сеть"; echo; echo "0) Назад"; echo "99) Главное меню"; echo
    read -r -p "> " c || c=""; case "$c" in
      1) show_config network "$id";; 2) create_client_conf network "$id"; pause;; 3) set_enabled network "$id" yes;; 4) set_enabled network "$id" no;; 5) edit_description network "$id";; 6) edit_network_lan "$id";; 7) rotate_client_keys network "$id";; 8) delete_network "$id"; return 0;; 0) return 0;; 99) NAV_MAIN=1; return 0;; esac
  done
}

peer_menu(){
  local id="$1" c state cfg
  while true; do
    clear_screen; state=OFF; [[ "$(peer_get "$id" enabled)" == yes ]] && state=ON; cfg=нет; [[ -f "$(peer_file "$id")" ]] && cfg=создан
    echo "========================================"; echo "                 Peer"; echo "========================================"; echo
    echo "VPN IP:       $(peer_get "$id" ip)"; echo "Описание:     $(peer_get "$id" description)"; echo "Конфиг:       $cfg"; echo "Состояние:    $state"; echo
    echo "1) Показать конфигурацию"; echo "2) Создать конфигурацию"; echo "3) Включить"; echo "4) Выключить"; echo "5) Изменить описание"; echo "6) Сменить ключи"; echo "7) Удалить peer"; echo; echo "0) Назад"; echo "99) Главное меню"; echo
    read -r -p "> " c || c=""; case "$c" in
      1) show_config peer "$id";; 2) create_client_conf peer "$id"; pause;; 3) set_enabled peer "$id" yes;; 4) set_enabled peer "$id" no;; 5) edit_description peer "$id";; 6) rotate_client_keys peer "$id";; 7) delete_peer "$id"; return 0;; 0) return 0;; 99) NAV_MAIN=1; return 0;; esac
  done
}

networks_menu(){ local x; while true; do x="$(choose_network)"; case "$x" in __BACK__) return;; __MAIN__) NAV_MAIN=1; return;; __ADD__) add_network;; __INVALID__) continue;; *) network_menu "$x"; [[ "$NAV_MAIN" == 1 ]] && return;; esac; done; }
peers_menu(){ local x; while true; do x="$(choose_peer)"; case "$x" in __BACK__) return;; __MAIN__) NAV_MAIN=1; return;; __ADD__) add_peer;; __INVALID__) continue;; *) peer_menu "$x"; [[ "$NAV_MAIN" == 1 ]] && return;; esac; done; }

rotate_server_private(){
  local backup old tmp
  clear_screen; echo "========================================"; echo "       Смена PrivateKey сервера"; echo "========================================"; echo; echo "PublicKey сервера будет обновлён во всех сохранённых конфигурациях."; echo
  yesno "Продолжить" || return 0
  backup="$(persistent_backup)"; echo "Сохранён: $backup"; old="$(ini_get awg private_key)"; tmp="$(mktemp -d)"; cp -a "$NETWORKS_DIR" "$tmp/networks"; cp -a "$PEERS_DIR" "$tmp/peers"
  ini_set awg private_key "$(awg_exec genkey)"
  if sync_all_clients && apply_server no; then rm -rf "$tmp"; echo "Готово. Все клиентские конфигурации нужно заново установить."; else ini_set awg private_key "$old"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$tmp/networks" "$NETWORKS_DIR"; mv "$tmp/peers" "$PEERS_DIR"; rm -rf "$tmp"; cp "$backup" "$AWG_CONF"; docker restart "$(s2s_container)" >/dev/null || true; echo "Ошибка. Выполнен откат."; fi
  pause
}

rotate_header(){
  local backup old tmp
  clear_screen; echo "========================================"; echo "      Смена HeaderProtectionKey"; echo "========================================"; echo; echo "Все сохранённые конфигурации будут обновлены."; echo
  yesno "Продолжить" || return 0
  backup="$(persistent_backup)"; echo "Сохранён: $backup"; old="$(ini_get awg header_protection_key)"; tmp="$(mktemp -d)"; cp -a "$NETWORKS_DIR" "$tmp/networks"; cp -a "$PEERS_DIR" "$tmp/peers"
  ini_set awg header_protection_key "$(awg_exec genpsk)"
  if sync_all_clients && apply_server no; then rm -rf "$tmp"; echo "Готово. Все клиентские конфигурации нужно заново установить."; else ini_set awg header_protection_key "$old"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$tmp/networks" "$NETWORKS_DIR"; mv "$tmp/peers" "$PEERS_DIR"; rm -rf "$tmp"; cp "$backup" "$AWG_CONF"; docker restart "$(s2s_container)" >/dev/null || true; echo "Ошибка. Выполнен откат."; fi
  pause
}

edit_endpoint_host(){
  local old new tmp
  clear_screen; echo "========================================"; echo "       Изменить адрес сервера"; echo "========================================"; echo
  old="$(ini_get server endpoint_host)"; echo "Текущий адрес: $old"; echo "Endpoint:      $(endpoint_value)"; echo
  read -r -p "Новый IP или DNS без порта (Enter — отмена): " new || new=""
  new="$(trim "$new")"; [[ -n "$new" ]] || return 0
  if [[ "$new" == *:* || "$new" == *[[:space:]]* ]]; then echo "Нужно ввести IP или DNS-имя без порта."; pause; return 0; fi
  tmp="$(mktemp -d)"; cp -a "$NETWORKS_DIR" "$tmp/networks"; cp -a "$PEERS_DIR" "$tmp/peers"; ini_set server endpoint_host "$new"
  if sync_all_clients; then rm -rf "$tmp"; echo "Сохранённые конфигурации обновлены. Сервер перезапускать не нужно."; else ini_set server endpoint_host "$old"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$tmp/networks" "$NETWORKS_DIR"; mv "$tmp/peers" "$PEERS_DIR"; rm -rf "$tmp"; echo "Ошибка. Изменение отменено."; fi; pause
}

port_busy(){
  local p="$1" c
  if command -v ss >/dev/null 2>&1 && ss -H -lun 2>/dev/null | awk '{print $5}' | grep -Eq "(^|:)$p$"; then
    return 0
  fi
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    docker port "$c" 2>/dev/null | grep -Eq "(^|:)${p}(/udp)?([[:space:]]|$)|->.*:${p}([[:space:]]|$)" && return 0
  done < <(docker ps -q 2>/dev/null)
  return 1
}

valid_udp_port(){
  [[ "$1" =~ ^[0-9]+$ ]] && ((10#$1 >= 1 && 10#$1 <= 65535))
}

run_s2s_container(){
  local c="$1" image="$2" port="$3"
  docker run -d \
    --name "$c" \
    --restart always \
    --privileged \
    --cap-add NET_ADMIN \
    --cap-add SYS_MODULE \
    --sysctl net.ipv4.ip_forward=1 \
    -p "$port:$port/udp" \
    -v "$BASE_DIR:/opt/amnezia" \
    -v /lib/modules:/lib/modules:ro \
    "$image" >/dev/null
}

verify_s2s_container(){
  local c="$1" port="$2" published listen
  docker ps --format '{{.Names}}' | grep -qx "$c" || return 1
  docker exec "$c" awg show awg0 >/dev/null 2>&1 || return 1
  listen="$(docker exec "$c" awg show awg0 listen-port 2>/dev/null | tr -d '[:space:]')"
  [[ "$listen" == "$port" ]] || return 1
  published="$(docker port "$c" "$port/udp" 2>/dev/null || true)"
  [[ -n "$published" ]] || return 1
  ! docker exec "$c" iptables -t nat -S 2>/dev/null | grep -q MASQUERADE
}

edit_listen_port(){
  local old new c image tmp newconf rollback_ok=no
  clear_screen; echo "========================================"; echo "          Изменить UDP-порт"; echo "========================================"; echo
  old="$(ini_get server listen_port)"; c="$(s2s_container)"
  echo "Текущий UDP-порт: $old"
  echo "Endpoint:          $(endpoint_value)"; echo
  read -r -p "Новый UDP-порт (Enter — отмена): " new || new=""
  new="$(trim "$new")"; [[ -n "$new" ]] || return 0
  valid_udp_port "$new" || { echo "Нужно ввести UDP-порт 1-65535."; pause; return 0; }
  [[ "$new" != "$old" ]] || { echo "Это уже текущий порт."; pause; return 0; }
  port_busy "$new" && { echo "UDP-порт $new уже используется."; pause; return 0; }
  docker ps --format '{{.Names}}' | grep -qx "$c" || { echo "Контейнер $c не запущен."; pause; return 0; }
  image="$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null || true)"
  [[ -n "$image" ]] || { echo "Не удалось определить Docker image контейнера $c."; pause; return 0; }

  echo "Будут обновлены ListenPort, Endpoint всех сохранённых конфигураций"
  echo "и Docker-публикация UDP-порта. Контейнер $c будет пересоздан."
  echo "При ошибке менеджер вернёт старый порт и старые конфигурации."
  echo "Временный backup после успешной операции будет удалён."; echo
  yesno "Продолжить" || return 0

  tmp="$(mktemp -d /tmp/s2s-port-change.XXXXXX)"
  cp "$MANAGER_CONF" "$tmp/s2s-manager.conf"
  cp "$AWG_CONF" "$tmp/awg0.conf"
  cp -a "$NETWORKS_DIR" "$tmp/networks"
  cp -a "$PEERS_DIR" "$tmp/peers"

  ini_set server listen_port "$new"
  if ! sync_all_clients; then
    cp "$tmp/s2s-manager.conf" "$MANAGER_CONF"
    rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; cp -a "$tmp/networks" "$NETWORKS_DIR"; cp -a "$tmp/peers" "$PEERS_DIR"
    rm -rf "$tmp"; echo "Ошибка обновления клиентских конфигураций. Изменение отменено."; pause; return 0
  fi
  newconf="$(mktemp "${AWG_CONF}.new.XXXXXX")"
  if ! build_server_conf "$newconf"; then
    cp "$tmp/s2s-manager.conf" "$MANAGER_CONF"; cp "$tmp/awg0.conf" "$AWG_CONF"
    rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; cp -a "$tmp/networks" "$NETWORKS_DIR"; cp -a "$tmp/peers" "$PEERS_DIR"
    rm -f "$newconf"; rm -rf "$tmp"; echo "Ошибка подготовки серверной конфигурации. Изменение отменено."; pause; return 0
  fi
  mv "$newconf" "$AWG_CONF"

  docker rm -f "$c" >/dev/null 2>&1 || true
  if run_s2s_container "$c" "$image" "$new" && sleep 2 && verify_s2s_container "$c" "$new"; then
    rm -rf "$tmp"
    echo "UDP-порт изменён: $old -> $new"
    echo "Endpoint: $(endpoint_value)"
    echo "Временный backup удалён."
    pause; return 0
  fi

  echo "Не удалось запустить S2S на новом порту. Выполняю откат..." >&2
  docker rm -f "$c" >/dev/null 2>&1 || true
  cp "$tmp/s2s-manager.conf" "$MANAGER_CONF"; cp "$tmp/awg0.conf" "$AWG_CONF"
  rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; cp -a "$tmp/networks" "$NETWORKS_DIR"; cp -a "$tmp/peers" "$PEERS_DIR"
  if run_s2s_container "$c" "$image" "$old" && sleep 2 && verify_s2s_container "$c" "$old"; then rollback_ok=yes; fi
  rm -rf "$tmp"
  if [[ "$rollback_ok" == yes ]]; then
    echo "Старый порт $old восстановлен. Временный backup удалён."
  else
    echo "КРИТИЧЕСКАЯ ОШИБКА: автоматический откат контейнера не удался." >&2
    echo "Конфигурационные файлы возвращены к старому порту $old, но контейнер нужно восстановить вручную." >&2
  fi
  pause
}

edit_awg(){
  local i k n old new backup tmp shown
  while true; do
    clear_screen; echo "========================================"; echo "        Параметры AWG3.1 сервера"; echo "========================================"; echo; echo "Выберите номер параметра:"; echo
    i=1; for k in "${AWG_EDIT_KEYS[@]}"; do shown="$(ini_get awg "$k")"; printf '%-4s %-28s %s\n' "$i)" "$k" "$shown"; i=$((i+1)); done
    echo; echo "0) Назад"; echo "99) Главное меню"; echo; read -r -p "Выберите № параметра: " n || n=""; n="$(trim "$n")"; [[ -n "$n" ]] || continue; [[ "$n" == 0 ]] && return 0; [[ "$n" == 99 ]] && { NAV_MAIN=1; return 0; }
    [[ "$n" =~ ^[0-9]+$ ]] && ((n>=1 && n<=${#AWG_EDIT_KEYS[@]})) || { echo "Нужно ввести номер из списка."; pause; continue; }
    k="${AWG_EDIT_KEYS[$((n-1))]}"; old="$(ini_get awg "$k")"; clear_screen; echo "========================================"; echo "           Изменить: $k"; echo "========================================"; echo; echo "Текущее значение: $old"; echo; read -r -p "Новое значение (Enter — отмена): " new || new=""; new="$(trim "$new")"; [[ -n "$new" ]] || continue
    backup="$(persistent_backup)"; echo "Сохранён: $backup"; tmp="$(mktemp -d)"; cp -a "$NETWORKS_DIR" "$tmp/networks"; cp -a "$PEERS_DIR" "$tmp/peers"; ini_set awg "$k" "$new"
    if sync_all_clients && apply_server no; then rm -rf "$tmp"; echo "Готово. Сохранённые клиентские конфигурации обновлены."; else ini_set awg "$k" "$old"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$tmp/networks" "$NETWORKS_DIR"; mv "$tmp/peers" "$PEERS_DIR"; rm -rf "$tmp"; cp "$backup" "$AWG_CONF"; docker restart "$(s2s_container)" >/dev/null || true; echo "Ошибка. Выполнен откат."; fi; pause
  done
}

rotate_all(){
  local backup oldconf tmp id f
  clear_screen; echo "========================================"; echo "       Полная ротация ключей S2S"; echo "========================================"; echo; echo "Будут сменены ключ сервера, HeaderProtectionKey, PrivateKey и PSK всех существующих конфигураций."; echo
  yesno "Продолжить" || return 0
  backup="$(persistent_backup)"; echo "Сохранён: $backup"; oldconf="$(mktemp)"; cp "$MANAGER_CONF" "$oldconf"; tmp="$(mktemp -d)"; cp -a "$NETWORKS_DIR" "$tmp/networks"; cp -a "$PEERS_DIR" "$tmp/peers"
  ini_set awg private_key "$(awg_exec genkey)"; ini_set awg header_protection_key "$(awg_exec genpsk)"
  while IFS= read -r id; do f="$(network_file "$id")"; [[ -f "$f" ]] && write_client_conf network "$id" "$(awg_exec genkey)" "$(awg_exec genpsk)"; done < <(network_ids)
  while IFS= read -r id; do f="$(peer_file "$id")"; [[ -f "$f" ]] && write_client_conf peer "$id" "$(awg_exec genkey)" "$(awg_exec genpsk)"; done < <(peer_ids)
  if apply_server no; then rm -f "$oldconf"; rm -rf "$tmp"; echo "Полная ротация завершена. Все клиентские конфигурации нужно заново установить."; else cp "$oldconf" "$MANAGER_CONF"; rm -f "$oldconf"; rm -rf "$NETWORKS_DIR" "$PEERS_DIR"; mv "$tmp/networks" "$NETWORKS_DIR"; mv "$tmp/peers" "$PEERS_DIR"; rm -rf "$tmp"; cp "$backup" "$AWG_CONF"; docker restart "$(s2s_container)" >/dev/null || true; echo "Ошибка. Выполнен откат."; fi
  pause
}

server_menu(){
  local c
  while true; do
    clear_screen; echo "========================================"; echo "          Сервер и ключи"; echo "========================================"; echo; echo "Server IP:  $(ini_get server server_ip)"; echo "ListenPort: $(ini_get server listen_port)"; echo "Endpoint:   $(endpoint_value)"; echo
    echo "1) Изменить адрес сервера"; echo "2) Изменить UDP-порт"; echo "3) Сменить PrivateKey сервера"; echo "4) Сменить HeaderProtectionKey"; echo "5) Изменить AWG3.1 параметр"; echo "6) Полная ротация всех ключей"; echo; echo "0) Назад"; echo "99) Главное меню"; echo
    read -r -p "> " c || c=""; case "$c" in 1) edit_endpoint_host;; 2) edit_listen_port;; 3) rotate_server_private;; 4) rotate_header;; 5) edit_awg; [[ "$NAV_MAIN" == 1 ]] && return;; 6) rotate_all;; 0) return;; 99) NAV_MAIN=1; return;; esac
  done
}

main_menu(){
  local c
  while true; do
    NAV_MAIN=0; clear_screen; echo "========================================"; echo "       Amnezia S2S Manager v${S2S_MANAGER_VERSION}"; echo "========================================"; echo
    echo "1) Статус сети"; echo "2) Сети"; echo "3) Peers"; echo "4) Сервер и ключи"; echo "0) Выход"; echo
    read -r -p "> " c || c=""; case "$c" in 1) show_status;; 2) networks_menu;; 3) peers_menu;; 4) server_menu;; 0) exit 0;; esac
  done
}

ensure_init || exit 0
main_menu
