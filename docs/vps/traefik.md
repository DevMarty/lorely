# Traefik

Общий вход для сервисов на VPS: принимает подключения на портах `80` и `443` и по домену передаёт нужному сервису. Для веб-сервисов сам выпускает сертификаты Let's Encrypt.

## Требования

- **Базовая установка** на VPS — [Базовая установка](./base).
- **Копия репозитория Lorely** на компьютере.

## Установка

### 1. Скопировать файлы

С компьютера:

```bash
scp -r <REPO>/docs/_assets/deploy/vps/traefik root@<VPS_IP>:/opt/lorely/
```

где `<REPO>` — папка с копией репозитория Lorely, `<VPS_IP>` — адрес VPS.

Повторный запуск обновляет файлы. То, что создано на сервере, остаётся.

### 2. Создать `.env`

На VPS:

```bash
echo 'LE_EMAIL=<LE_EMAIL>' > /opt/lorely/traefik/.env
```

где `<LE_EMAIL>` — email для уведомлений Let's Encrypt.

### 3. Подготовить файл сертификатов

```bash
touch /opt/lorely/traefik/acme.json
chmod 600 /opt/lorely/traefik/acme.json
```

Файл должен существовать до запуска: иначе Docker создаст на его месте каталог, и Traefik не запустится.

### 4. Подключить и запустить

```bash
cd /opt/lorely
grep -qx '  - traefik/compose.yml' docker-compose.yml || echo '  - traefik/compose.yml' >> docker-compose.yml
docker compose up -d
```

## Проверка

Проверить, что контейнер запущен:

```bash
docker compose ps traefik
```

В колонке `STATUS` должно быть `Up`, в колонке `PORTS` — порты `80` и `443`:

```text
NAME      IMAGE          ...   STATUS         PORTS
traefik   traefik:v3.7   ...   Up 7 seconds   0.0.0.0:80->80/tcp, [::]:80->80/tcp, 0.0.0.0:443->443/tcp, [::]:443->443/tcp
```

Проверить, что порты слушаются на сервере:

```bash
ss -tulpn | grep -E ':(80|443)\b'
```

Должно быть четыре строки `LISTEN` от `docker-proxy`: порты `80` и `443` для IPv4 (`0.0.0.0`) и IPv6 (`[::]`):

```text
tcp   LISTEN 0   4096   0.0.0.0:80    0.0.0.0:*   users:(("docker-proxy",...))
tcp   LISTEN 0   4096   0.0.0.0:443   0.0.0.0:*   users:(("docker-proxy",...))
tcp   LISTEN 0   4096      [::]:80       [::]:*   users:(("docker-proxy",...))
tcp   LISTEN 0   4096      [::]:443      [::]:*   users:(("docker-proxy",...))
```

Если в `STATUS` стоит `Restarting` или `Exited`, посмотреть причину в журнале:

```bash
docker compose logs traefik
```

## Файлы

Файлы компонента лежат в репозитории в [`docs/_assets/deploy/vps/traefik/`](https://github.com/DevMarty/lorely/tree/main/docs/_assets/deploy/vps/traefik), на VPS — в `/opt/lorely/traefik/`.

::: details Содержимое файлов

`compose.yml`:

<<< @/_assets/deploy/vps/traefik/compose.yml

:::
