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

```bash
docker compose ps traefik
ss -tulpn | grep -E ':(80|443)\b'
```

Контейнер `traefik` в состоянии `Up`, порты `80` и `443` открыты.

## Файлы

Файлы компонента лежат в репозитории в [`docs/_assets/deploy/vps/traefik/`](https://github.com/DevMarty/lorely/tree/main/docs/_assets/deploy/vps/traefik), на VPS — в `/opt/lorely/traefik/`.

::: details Содержимое файлов

`compose.yml`:

<<< @/_assets/deploy/vps/traefik/compose.yml

:::
