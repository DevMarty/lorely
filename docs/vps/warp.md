# Cloudflare WARP

Выход в интернет через Cloudflare WARP. Сайты видят адрес Cloudflare, а не адрес VPS: так открываются сервисы, которые не пускают с адресов хостингов.

WARP работает на самом сервере в режиме прокси и слушает только `127.0.0.1:40000`. Контейнеры туда не достают, поэтому рядом работает мост: он принимает подключения на `172.17.0.1:40000` — адресе сервера в сети Docker — и передаёт их в WARP.

```text
контейнер ──► 172.17.0.1:40000 (мост socat) ──► 127.0.0.1:40000 (WARP) ──► интернет
```

## Требования

- **Базовая установка** на VPS — [Базовая установка](./base).
- **Копия репозитория Lorely** на компьютере.

## Установка

### 1. Скопировать файлы

С компьютера:

```bash
scp -r <REPO>/docs/_assets/deploy/vps/warp root@<VPS_IP>:/opt/lorely/
```

где `<REPO>` — папка с копией репозитория Lorely, `<VPS_IP>` — адрес VPS.

Повторный запуск обновляет файлы.

### 2. Установить WARP

На VPS подключить репозиторий Cloudflare и установить клиент:

```bash
curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ $(lsb_release -cs) main" > /etc/apt/sources.list.d/cloudflare-client.list
apt update && apt install -y cloudflare-warp
```

### 3. Включить режим прокси

```bash
warp-cli --accept-tos registration new
warp-cli --accept-tos mode proxy
warp-cli --accept-tos connect
```

`--accept-tos` принимает условия Cloudflare без вопроса. В режиме прокси WARP не трогает сетевые настройки сервера: через него идёт только то, что явно направлено на порт `40000`.

### 4. Запустить мост для Docker

```bash
apt install -y socat
ln -sf /opt/lorely/warp/warp-docker-proxy.service /etc/systemd/system/warp-docker-proxy.service
systemctl daemon-reload
systemctl enable --now warp-docker-proxy
```

### 5. Пропустить контейнеры к мосту

Мост работает на самом сервере, поэтому подключения к нему из контейнеров проходят через `ufw`. Разрешить их из сетей Docker:

```bash
ufw allow from 172.16.0.0/12 to any port 40000 proto tcp
```

Снаружи мост недоступен: он слушает только адрес в сети Docker.

## Проверка

На VPS:

```bash
warp-cli status
curl -x socks5h://127.0.0.1:40000 -s https://www.cloudflare.com/cdn-cgi/trace | grep warp
```

Первая команда выводит `Status update: Connected`, вторая — `warp=on`.

Мост и доступ из контейнера:

```bash
systemctl is-active warp-docker-proxy
docker run --rm --network proxy curlimages/curl -s -x socks5h://172.17.0.1:40000 https://www.cloudflare.com/cdn-cgi/trace | grep warp
```

Первая команда выводит `active`, вторая — `warp=on`. Если вторая молчит или ждёт до таймаута, проверить правило `ufw` из шага 5.

Тестовый образ после проверки удалить:

```bash
docker rmi curlimages/curl
```

## Файлы

Файлы компонента лежат в репозитории в [`docs/_assets/deploy/vps/warp/`](https://github.com/DevMarty/lorely/tree/main/docs/_assets/deploy/vps/warp), на VPS — в `/opt/lorely/warp/`.

::: details Содержимое файлов

`warp-docker-proxy.service`:

<<< @/_assets/deploy/vps/warp/warp-docker-proxy.service {ini}

:::
