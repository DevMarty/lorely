# 3x-ui

Панель Xray: сервер VLESS и Hysteria2 для [обхода блокировок](/network/bypass), клиенты и их подписки. Вместе с ней ставится сайт-заглушка: если открыть домен в браузере, там обычная страница, а не VPN-сервер.

## Требования

- **Traefik** на VPS — [Traefik](./traefik).
- **Домен в Cloudflare** с A-записью, которая указывает на адрес VPS, без проксирования Cloudflare (серое облако): клиенты подключаются к VPS напрямую.
- **Копия репозитория Lorely** на компьютере.

## Установка

### 1. Скопировать файлы

С компьютера:

```bash
scp -r <REPO>/docs/_assets/deploy/vps/3x-ui root@<VPS_IP>:/opt/lorely/
```

где `<REPO>` — папка с копией репозитория Lorely, `<VPS_IP>` — адрес VPS.

Повторный запуск обновляет файлы. То, что создано на сервере, остаётся.

### 2. Создать `.env`

На VPS:

```bash
echo 'DOMAIN_NS=<DOMAIN_NS>' > /opt/lorely/3x-ui/.env
```

где `<DOMAIN_NS>` — домен для подключений, тот же, что в A-записи.

### 3. Подключить и запустить

```bash
cd /opt/lorely
grep -qx '  - 3x-ui/compose.yml' docker-compose.yml || echo '  - 3x-ui/compose.yml' >> docker-compose.yml
docker compose up -d
```

## Проверка

```bash
docker compose ps 3xui stub-site
ss -tulpn | grep -E ':(2053|2096|13683)\b'
```

Контейнеры `3xui` и `stub-site` в состоянии `Up`, порты открыты.

После установки на VPS доступно:

| Что | Где |
|---|---|
| панель 3x-ui | `http://<DOMAIN_NS>:2053` (после выпуска сертификата — `https://`), логин и пароль по умолчанию `admin` — сменить первым делом, см. [Настройка](#настроика) |
| подписки клиентов | порт `2096` |
| VLESS + TLS | `<DOMAIN_NS>:443`, через [Traefik](./traefik) |
| Hysteria2 | порт `13683/udp` |

VLESS, Hysteria2 и подписки заработают после настройки подключений и клиентов в панели.

## Настройка

::: info Черновик
Раздел ещё не написан: сертификат, VLESS + TLS, Hysteria2, подписка, клиенты.
:::

## Файлы

Файлы компонента лежат в репозитории в [`docs/_assets/deploy/vps/3x-ui/`](https://github.com/DevMarty/lorely/tree/main/docs/_assets/deploy/vps/3x-ui), на VPS — в `/opt/lorely/3x-ui/`.

::: details Содержимое файлов

`compose.yml`:

<<< @/_assets/deploy/vps/3x-ui/compose.yml

`stub/index.html`:

<<< @/_assets/deploy/vps/3x-ui/stub/index.html

:::
