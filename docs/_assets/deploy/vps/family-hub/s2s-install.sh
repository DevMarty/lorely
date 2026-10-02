#!/usr/bin/env bash
set -euo pipefail

S2S_INSTALL_VERSION="1.1.0"

# Amnezia S2S installer v1.1.0
# Creates a clean S2S hub from a working Amnezia/AWG container.
# It never copies cryptographic identity from the source container.

umask 077

if command -v locale >/dev/null 2>&1; then
  _loc="$(locale -a 2>/dev/null | awk 'tolower($0)=="c.utf8" || tolower($0)=="c.utf-8" {print; exit}')"
  [[ -n "${_loc:-}" ]] && export LC_ALL="$_loc"
  unset _loc
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RUN_DIR="$(pwd -P)"
TMP_DIR=""

cleanup() {
  [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"
}
trap cleanup EXIT

pause(){ echo; read -r -p "Нажмите Enter..." _ || true; }
trim(){ local s="$*"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
die(){ echo "ERROR: $*" >&2; exit 1; }
yesno(){ local a=""; read -r -p "$1 [y/N]: " a || true; [[ "$a" =~ ^[YyДд]$ ]]; }
confirm_default_yes(){ local a=""; read -r -p "$1 [Y/n]: " a || true; [[ -z "$a" || "$a" =~ ^[YyДд]$ ]]; }

read_default() {
  local prompt="$1" def="$2" out=""
  read -r -p "$prompt [$def]: " out || true
  out="$(trim "$out")"
  printf '%s' "${out:-$def}"
}

need_cmd(){ command -v "$1" >/dev/null 2>&1 || die "не найдена команда: $1"; }

valid_ipv4(){
  local ip="$1" a b c d x
  IFS=. read -r a b c d x <<< "$ip"
  [[ -z "${x:-}" && -n "${a:-}" && -n "${b:-}" && -n "${c:-}" && -n "${d:-}" ]] || return 1
  for x in "$a" "$b" "$c" "$d"; do [[ "$x" =~ ^[0-9]+$ ]] && ((10#$x >= 0 && 10#$x <= 255)) || return 1; done
}

valid_endpoint_host(){
  local h="$1"
  [[ -n "$h" && "$h" != *:* && "$h" != */* && "$h" != *[[:space:]]* ]]
}

ip_to_int(){
  local a b c d
  IFS=. read -r a b c d <<< "$1"
  echo $(( (10#$a << 24) + (10#$b << 16) + (10#$c << 8) + 10#$d ))
}

valid_cidr(){
  local cidr="$1" ip mask
  [[ "$cidr" == */* ]] || return 1
  ip="${cidr%/*}"; mask="${cidr#*/}"
  valid_ipv4 "$ip" && [[ "$mask" =~ ^[0-9]+$ ]] && ((10#$mask >= 1 && 10#$mask <= 32))
}

ip_in_cidr(){
  local ip="$1" cidr="$2" net mask bits ipi neti m
  net="${cidr%/*}"; bits="${cidr#*/}"
  valid_ipv4 "$ip" && valid_cidr "$cidr" || return 1
  ipi="$(ip_to_int "$ip")"; neti="$(ip_to_int "$net")"
  if (( bits == 0 )); then m=0; else m=$(( (0xFFFFFFFF << (32-bits)) & 0xFFFFFFFF )); fi
  (( (ipi & m) == (neti & m) ))
}

get_param(){
  local key="$1" file="$2"
  sed -n "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*//p" "$file" | head -n1
}

awg_key_name(){
  case "$1" in
    jc) echo Jc;; jmin) echo Jmin;; jmax) echo Jmax;;
    s1) echo S1;; s2) echo S2;; s3) echo S3;; s4) echo S4;;
    h1) echo H1;; h2) echo H2;; h3) echo H3;; h4) echo H4;;
    content_padding_addition) echo ContentPaddingAddition;;
    rekey_after_time) echo RekeyAfterTime;; rekey_timeout) echo RekeyTimeout;;
    reject_after_time) echo RejectAfterTime;; keepalive_timeout) echo KeepaliveTimeout;;
    max_handshake_attempts) echo MaxHandshakeAttempts;; random_trailers) echo RandomTrailers;;
    disable_cookies) echo DisableCookies;;
    *) return 1;;
  esac
}

AWG_KEYS=(jc jmin jmax s1 s2 s3 s4 h1 h2 h3 h4 content_padding_addition rekey_after_time rekey_timeout reject_after_time keepalive_timeout max_handshake_attempts random_trailers disable_cookies)

list_running_containers(){
  docker ps --format '{{.Names}}'
}

pad_cell(){
  local text="$1" width="$2" len pad
  len=${#text}
  (( len >= width )) && { printf '%s' "$text"; return; }
  pad=$((width-len))
  printf '%s%*s' "$text" "$pad" ''
}

choose_source_container(){
  local -a arr=() images=() awg_ok=()
  local c image ok i choice
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    arr+=("$c")
    images+=("$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null || echo '?')")
    if docker exec "$c" sh -lc 'command -v awg >/dev/null 2>&1' >/dev/null 2>&1; then ok="да"; else ok="нет"; fi
    awg_ok+=("$ok")
  done < <(list_running_containers)
  ((${#arr[@]} > 0)) || die "нет запущенных Docker-контейнеров"

  echo "Выберите работающий контейнер Amnezia/AWG, который будет использован как шаблон."
  echo "Показаны все запущенные контейнеры; в колонке AWG отмечено наличие команды awg."
  echo
  pad_cell "№" 3; printf '  '; pad_cell "КОНТЕЙНЕР" 28; printf '  '; pad_cell "IMAGE" 40; printf '  %s\n' "AWG"
  pad_cell "---" 3; printf '  '; pad_cell "----------------------------" 28; printf '  '; pad_cell "----------------------------------------" 40; printf '  %s\n' "---"
  for ((i=0; i<${#arr[@]}; i++)); do
    pad_cell "$((i+1))" 3; printf '  '; pad_cell "${arr[$i]}" 28; printf '  '; pad_cell "${images[$i]}" 40; printf '  %s\n' "${awg_ok[$i]}"
  done
  echo
  while true; do
    read -r -p "Выберите № контейнера-шаблона: " choice || true
    if [[ "$choice" =~ ^[0-9]+$ ]] && ((choice >= 1 && choice <= ${#arr[@]})); then
      if [[ "${awg_ok[$((choice-1))]}" != "да" ]]; then
        echo "В этом контейнере команда awg не найдена. Выберите другой контейнер."
        continue
      fi
      break
    fi
    echo "Введите номер из списка."
  done
  SOURCE_CONTAINER="${arr[$((choice-1))]}"
  SOURCE_IMAGE="${images[$((choice-1))]}"
  echo
}

capture_source_conf(){
  SOURCE_CONF="$TMP_DIR/source-awg0.conf"
  if docker exec "$SOURCE_CONTAINER" awg showconf awg0 >"$SOURCE_CONF" 2>/dev/null && [[ -s "$SOURCE_CONF" ]]; then
    return 0
  fi

  local path
  path="$(docker exec "$SOURCE_CONTAINER" sh -lc 'find /opt/amnezia -type f -name awg0.conf 2>/dev/null | head -n1' 2>/dev/null || true)"
  [[ -n "$path" ]] || die "в $SOURCE_CONTAINER не удалось получить конфигурацию awg0"
  docker exec "$SOURCE_CONTAINER" cat "$path" >"$SOURCE_CONF" || die "не удалось прочитать $path"
  [[ -s "$SOURCE_CONF" ]] || die "получена пустая конфигурация awg0"
}

capture_start_script(){
  local path
  path="$(docker exec "$SOURCE_CONTAINER" sh -lc '
    for p in /opt/amnezia/start.sh /opt/amnezia/awg/start.sh; do [ -f "$p" ] && { echo "$p"; exit; }; done
    find /opt/amnezia -maxdepth 4 -type f -name start.sh 2>/dev/null | head -n1
  ' 2>/dev/null || true)"
  [[ -n "$path" ]] || die "в выбранном контейнере не найден start.sh"
  SOURCE_START="$TMP_DIR/start.sh.source"
  docker cp "$SOURCE_CONTAINER:$path" "$SOURCE_START" >/dev/null || die "не удалось скопировать $path"
  chmod 700 "$SOURCE_START"
}

choose_manager_source(){
  local local_manager="$SCRIPT_DIR/s2s-manager.sh"
  [[ -f "$local_manager" ]] || die "рядом с установщиком не найден s2s-manager.sh: $local_manager"
  bash -n "$local_manager" || die "s2s-manager.sh рядом с установщиком не проходит bash -n"
  grep -Eq '^S2S_MANAGER_VERSION="1\.1\.0"$' "$local_manager" || die "рядом нужен s2s-manager.sh версии 1.1.0"
  MANAGER_SOURCE="$local_manager"
}

copy_and_clean_start(){
  local target_dir="$1" matches="$TMP_DIR/masquerade-lines.txt" count
  MASQUERADE_REMOVED=0
  cp "$SOURCE_START" "$target_dir/start.sh"
  chmod 700 "$target_dir/start.sh"

  grep -n 'MASQUERADE' "$target_dir/start.sh" >"$matches" || true
  echo
  if [[ -s "$matches" ]]; then
    echo "S2S-контейнер нужен для маршрутизации между VPN и удалёнными сетями."
    echo "Правила MASQUERADE из обычного Internet-VPN здесь не нужны: они подменяют"
    echo "адрес источника и мешают нормальной маршрутизации между удалёнными LAN."
    echo "В start.sh контейнера-шаблона найдены такие правила:"
    cat "$matches"
    echo "Удаляю их из S2S start.sh."
    count="$(wc -l <"$matches" | tr -d ' ')"
    local cleaned="$TMP_DIR/start.sh.cleaned"
    sed '/MASQUERADE/d' "$target_dir/start.sh" >"$cleaned"
    mv "$cleaned" "$target_dir/start.sh"
    chmod 700 "$target_dir/start.sh"
    MASQUERADE_REMOVED="$count"
  else
    echo "В start.sh правил MASQUERADE не найдено; изменений не требуется."
  fi
}

port_busy(){
  local p="$1"
  if command -v ss >/dev/null 2>&1 && ss -H -lun 2>/dev/null | awk '{print $5}' | grep -Eq "(^|:)${p}$"; then return 0; fi
  docker ps --format '{{.Ports}}' | grep -Eq "(^|[^0-9])${p}->|:${p}->" && return 0
  return 1
}

random_free_udp_port(){
  local p i
  for ((i=0; i<500; i++)); do
    # 20000..60000 inclusive. /dev/urandom avoids predictable $RANDOM reuse.
    if command -v od >/dev/null 2>&1; then
      p=$((20000 + ($(od -An -N4 -tu4 /dev/urandom 2>/dev/null | tr -d ' ') % 40001)))
    else
      p=$((20000 + (RANDOM % 20001) * 2 + (RANDOM % 2)))
      ((p > 60000)) && p=$((20000 + (p % 40001)))
    fi
    port_busy "$p" || { printf '%s' "$p"; return 0; }
  done
  return 1
}

detect_public_ip(){
  local ip=""
  if command -v curl >/dev/null 2>&1; then
    ip="$(curl -4 -fsS --max-time 3 https://api.ipify.org 2>/dev/null || true)"
    valid_ipv4 "$ip" || ip=""
  fi
  printf '%s' "$ip"
}

main(){
  clear || true
  echo "========================================"
  echo "       Установка Amnezia S2S v1.1.0"
  echo "========================================"
  echo
  echo "Установщик создаст отдельный S2S-контейнер на основе работающего"
  echo "Amnezia/AWG-контейнера: скопирует совместимую логику запуска и"
  echo "AWG3.x-параметры, создаст новые криптографические ключи, удалит"
  echo "MASQUERADE из S2S start.sh и подготовит пустую конфигурацию без"
  echo "сетей и peers."
  echo
  if ! confirm_default_yes "Продолжить установку?"; then
    echo "Установка отменена."
    exit 0
  fi
  echo

  need_cmd docker
  docker info >/dev/null 2>&1 || die "Docker недоступен. Запустите от пользователя с доступом к Docker."
  TMP_DIR="$(mktemp -d /tmp/install-s2s.XXXXXX)"

  choose_source_container
  capture_source_conf
  capture_start_script

  echo "Параметры установки. Enter принимает значение в квадратных скобках."
  echo

  INSTALL_DIR="$(read_default 'Каталог установки' "$SCRIPT_DIR")"
  [[ "$INSTALL_DIR" = /* ]] || INSTALL_DIR="$(cd "$RUN_DIR" && realpath -m "$INSTALL_DIR")"

  # Do not write anything into INSTALL_DIR before the final confirmation.
  if [[ -e "$INSTALL_DIR/s2s-manager.conf" || -e "$INSTALL_DIR/awg/awg0.conf" ]]; then
    die "в $INSTALL_DIR уже есть установленная S2S-конфигурация"
  fi
  install_parent="$(dirname "$INSTALL_DIR")"
  while [[ ! -d "$install_parent" && "$install_parent" != "/" ]]; do install_parent="$(dirname "$install_parent")"; done
  [[ -d "$install_parent" && -w "$install_parent" ]] || die "нет прав создать каталог $INSTALL_DIR"

  choose_manager_source

  NEW_CONTAINER="$(read_default 'Имя нового контейнера' 'family-hub')"
  [[ "$NEW_CONTAINER" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "некорректное имя контейнера"
  if docker ps -a --format '{{.Names}}' | grep -qx "$NEW_CONTAINER"; then
    die "контейнер $NEW_CONTAINER уже существует; установщик его не удаляет и не заменяет"
  fi

  IMAGE="$(read_default 'Docker image' "$SOURCE_IMAGE")"

  local default_port public_ip entered
  default_port="$(random_free_udp_port)" || die "не удалось подобрать свободный UDP-порт в диапазоне 20000-60000"
  while true; do
    read -r -p "UDP ListenPort [случайный свободный: $default_port]: " entered || true
    entered="$(trim "$entered")"
    LISTEN_PORT="${entered:-$default_port}"
    [[ "$LISTEN_PORT" =~ ^[0-9]+$ ]] && ((LISTEN_PORT >= 1 && LISTEN_PORT <= 65535)) || { echo "Нужен порт 1-65535."; continue; }
    if port_busy "$LISTEN_PORT"; then
      echo "Порт $LISTEN_PORT/udp уже используется."
      default_port="$(random_free_udp_port)" || die "не удалось подобрать другой свободный UDP-порт"
      echo "Новый случайный свободный порт: $default_port"
      continue
    fi
    break
  done

  while true; do
    TRANSPORT_NETWORK="$(read_default 'Transport network' '10.200.1.0/24')"
    if valid_cidr "$TRANSPORT_NETWORK" && [[ "${TRANSPORT_NETWORK#*/}" == "24" ]]; then break; fi
    echo "Нужна IPv4 сеть /24, например 10.200.1.0/24."
  done
  while true; do
    SERVER_IP="$(read_default 'Server IP' '10.200.1.1')"
    if valid_ipv4 "$SERVER_IP" && ip_in_cidr "$SERVER_IP" "$TRANSPORT_NETWORK"; then break; fi
    echo "Server IP должен быть полным IPv4-адресом внутри $TRANSPORT_NETWORK."
  done

  public_ip="$(detect_public_ip)"
  [[ -n "$public_ip" ]] || echo "Публичный IP определить не удалось, введите адрес сервера вручную."
  while true; do
    if [[ -n "$public_ip" ]]; then
      ENDPOINT_HOST="$(read_default 'Endpoint host (IP или DNS, без порта)' "$public_ip")"
    else
      read -r -p 'Endpoint host (IP или DNS, без порта): ' ENDPOINT_HOST || true
      ENDPOINT_HOST="$(trim "$ENDPOINT_HOST")"
    fi
    valid_endpoint_host "$ENDPOINT_HOST" && break
    echo "Введите IP или DNS-имя без порта, например 203.0.113.10 или vpn.example.org."
  done
  echo
  echo "Параметры AWG3.x прочитаны из работающего контейнера '$SOURCE_CONTAINER'."
  echo "Нажмите Enter, чтобы оставить найденное значение, или введите новое."
  echo "PrivateKey и HeaderProtectionKey контейнера-шаблона не копируются."

  declare -A AWG_VALUES=()
  local k n v chosen
  for k in "${AWG_KEYS[@]}"; do
    n="$(awg_key_name "$k")"
    v="$(get_param "$n" "$SOURCE_CONF")"
    [[ -n "$v" ]] || { echo "Параметр $n не найден в работающем awg0."; v=""; }
    while true; do
      if [[ -n "$v" ]]; then
        read -r -p "$n [$v]: " chosen || true
        chosen="$(trim "$chosen")"
        chosen="${chosen:-$v}"
      else
        read -r -p "$n (обязательно): " chosen || true
        chosen="$(trim "$chosen")"
      fi
      [[ -n "$chosen" ]] && break
      echo "$n не может быть пустым."
    done
    AWG_VALUES[$k]="$chosen"
  done
  while true; do
    KEEPALIVE="$(read_default 'PersistentKeepalive' '25')"
    [[ "$KEEPALIVE" =~ ^[0-9]+$ ]] && break
    echo "PersistentKeepalive должен быть числом."
  done

  echo "Генерирую отдельные Server PrivateKey и HeaderProtectionKey для нового S2S."
  SERVER_PRIVATE_KEY="$(docker exec "$SOURCE_CONTAINER" awg genkey)"
  HEADER_PROTECTION_KEY="$(docker exec "$SOURCE_CONTAINER" awg genpsk)"
  [[ -n "$SERVER_PRIVATE_KEY" && -n "$HEADER_PROTECTION_KEY" ]] || die "не удалось сгенерировать новые ключи"

  STAGE_DIR="$TMP_DIR/stage"
  mkdir -p "$STAGE_DIR/awg" "$STAGE_DIR/networks" "$STAGE_DIR/peers"
  cp "$MANAGER_SOURCE" "$STAGE_DIR/s2s-manager.sh"
  chmod 700 "$STAGE_DIR/s2s-manager.sh"
  copy_and_clean_start "$STAGE_DIR"

  {
    echo "[server]"
    echo "container = $NEW_CONTAINER"
    echo "endpoint_host = $ENDPOINT_HOST"
    echo "transport_network = $TRANSPORT_NETWORK"
    echo "server_ip = $SERVER_IP"
    echo "listen_port = $LISTEN_PORT"
    echo
    echo "[awg]"
    echo "private_key = $SERVER_PRIVATE_KEY"
    for k in "${AWG_KEYS[@]}"; do echo "$k = ${AWG_VALUES[$k]}"; done
    echo "header_protection_key = $HEADER_PROTECTION_KEY"
    echo "persistent_keepalive = $KEEPALIVE"
  } >"$STAGE_DIR/s2s-manager.conf"
  chmod 600 "$STAGE_DIR/s2s-manager.conf"

  {
    echo "[Interface]"
    echo "Address = $SERVER_IP/${TRANSPORT_NETWORK#*/}"
    echo "PrivateKey = $SERVER_PRIVATE_KEY"
    echo "ListenPort = $LISTEN_PORT"
    for k in "${AWG_KEYS[@]}"; do echo "$(awg_key_name "$k") = ${AWG_VALUES[$k]}"; done
    echo "HeaderProtectionKey = $HEADER_PROTECTION_KEY"
  } >"$STAGE_DIR/awg/awg0.conf"
  chmod 600 "$STAGE_DIR/awg/awg0.conf"

  # Sanity checks before starting Docker.
  bash -n "$STAGE_DIR/s2s-manager.sh" || die "s2s-manager.sh не проходит bash -n"
  bash -n "$STAGE_DIR/start.sh" || die "start.sh не проходит bash -n"
  grep -q '^endpoint_host = ' "$STAGE_DIR/s2s-manager.conf" || die "в manager config отсутствует endpoint_host"
  grep -q '^persistent_keepalive = ' "$STAGE_DIR/s2s-manager.conf" || die "в manager config отсутствует persistent_keepalive"
  grep -q '^key_container = ' "$STAGE_DIR/s2s-manager.conf" && die "в manager config неожиданно остался key_container"
  grep -q '^endpoint = ' "$STAGE_DIR/s2s-manager.conf" && die "в manager config неожиданно остался старый endpoint"
  grep -q '^\[Peer\]' "$STAGE_DIR/awg/awg0.conf" && die "в начальном awg0.conf неожиданно есть Peer"
  grep -q 'MASQUERADE' "$STAGE_DIR/start.sh" && die "в start.sh остался MASQUERADE"
  echo
  echo "========================================"
  echo "Проверка параметров перед запуском"
  echo "========================================"
  echo
  summary_row(){ pad_cell "$1" 28; printf ' %s\n' "$2"; }
  summary_row 'Каталог установки:' "$INSTALL_DIR"
  summary_row 'Контейнер-шаблон:' "$SOURCE_CONTAINER"
  summary_row 'Docker image:' "$IMAGE"
  summary_row 'Новый контейнер:' "$NEW_CONTAINER"
  summary_row 'UDP ListenPort:' "$LISTEN_PORT"
  summary_row 'Transport network:' "$TRANSPORT_NETWORK"
  summary_row 'Server IP:' "$SERVER_IP"
  summary_row 'Endpoint:' "$ENDPOINT_HOST:$LISTEN_PORT"
  summary_row 'PersistentKeepalive:' "$KEEPALIVE"
  summary_row 'Сетей при старте:' '0'
  summary_row 'Peers при старте:' '0'
  summary_row 'Server PrivateKey:' 'новый, сгенерирован'
  summary_row 'HeaderProtectionKey:' 'новый, сгенерирован'
  if (( MASQUERADE_REMOVED > 0 )); then
    summary_row 'MASQUERADE:' "удалено строк: $MASQUERADE_REMOVED"
  else
    summary_row 'MASQUERADE:' 'в шаблоне не найден'
  fi
  echo
  echo "AWG3.x:"
  for k in "${AWG_KEYS[@]}"; do
    printf '  '; pad_cell "$(awg_key_name "$k")" 28; printf ' %s\n' "${AWG_VALUES[$k]}"
  done
  echo
  if ! confirm_default_yes "Все параметры верны. Создать файлы и запустить контейнер?"; then
    echo "Установка отменена. В $INSTALL_DIR ничего не записано."
    exit 0
  fi

  # Recheck the port immediately before Docker publish.
  port_busy "$LISTEN_PORT" && die "порт $LISTEN_PORT/udp успел заняться; запустите установщик снова или выберите другой порт"

  if [[ -e "$INSTALL_DIR/s2s-manager.conf" || -e "$INSTALL_DIR/awg/awg0.conf" ]]; then
    die "перед запуском в $INSTALL_DIR появилась существующая S2S-конфигурация; ничего не перезаписываю"
  fi
  mkdir -p "$INSTALL_DIR"
  cp -a "$STAGE_DIR/." "$INSTALL_DIR/"
  echo "✓ Файлы установки записаны в $INSTALL_DIR"

  HUB_IMAGE="$NEW_CONTAINER:local"
  docker tag "$IMAGE" "$HUB_IMAGE" || die "не удалось создать образ $HUB_IMAGE"
  echo "✓ Образ $IMAGE сохранён как $HUB_IMAGE"

  echo "✓ Запускаю контейнер $NEW_CONTAINER..."

  docker run -d \
    --name "$NEW_CONTAINER" \
    --restart always \
    --privileged \
    --cap-add NET_ADMIN \
    --cap-add SYS_MODULE \
    --sysctl net.ipv4.ip_forward=1 \
    -p "$LISTEN_PORT:$LISTEN_PORT/udp" \
    -v "$INSTALL_DIR:/opt/amnezia" \
    -v /lib/modules:/lib/modules:ro \
    "$HUB_IMAGE" >/dev/null

  sleep 2
  if ! docker ps --format '{{.Names}}' | grep -qx "$NEW_CONTAINER"; then
    echo
    docker logs --tail 100 "$NEW_CONTAINER" 2>&1 || true
    die "контейнер не остался запущенным"
  fi
  if ! docker exec "$NEW_CONTAINER" awg show awg0 >/dev/null 2>&1; then
    echo
    docker logs --tail 100 "$NEW_CONTAINER" 2>&1 || true
    die "awg0 не поднялся"
  fi

  local addr routes nat peer_count
  addr="$(docker exec "$NEW_CONTAINER" ip -4 addr show awg0 2>/dev/null || true)"
  echo "$addr" | grep -q "$SERVER_IP/" || die "на awg0 не найден адрес $SERVER_IP"
  peer_count="$(docker exec "$NEW_CONTAINER" awg show awg0 peers 2>/dev/null | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"
  [[ "$peer_count" == 0 ]] || die "в новом awg0 неожиданно есть peers"
  nat="$(docker exec "$NEW_CONTAINER" iptables -t nat -S 2>/dev/null || true)"
  if grep -q 'MASQUERADE' <<<"$nat"; then
    echo "$nat"
    die "в новом контейнере обнаружен MASQUERADE"
  fi
  routes="$(docker exec "$NEW_CONTAINER" ip route 2>/dev/null || true)"

  echo "========================================"
  echo "       Установка успешно завершена"
  echo "========================================"
  echo
  echo "Контейнер: $NEW_CONTAINER"
  echo "Каталог:   $INSTALL_DIR"
  echo "AWG:       $SERVER_IP/${TRANSPORT_NETWORK#*/} UDP $LISTEN_PORT"
  echo "Сетей:     0"
  echo "Peers:     0"
  echo "NAT:       MASQUERADE отсутствует"
  echo
  echo "Маршруты контейнера:"
  echo "$routes"
  echo
  echo "Дальше:"
  echo "  cd '$INSTALL_DIR'"
  echo "  ./s2s-manager.sh"
}

main "$@"
