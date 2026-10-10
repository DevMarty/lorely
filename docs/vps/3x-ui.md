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

Порты панели, подписок и Hysteria2 — случайные, а не стандартные `2053` и `2096`: их первыми проверяют сканеры.

На VPS получить три случайных порта и сохранить их в Bitwarden:

```bash
shuf -i 20000-60000 -n 3
```

Записать домен и порты в `.env`:

```bash
printf 'DOMAIN_NS=<DOMAIN_NS>\nPANEL_PORT=<PANEL_PORT>\nSUB_PORT=<SUB_PORT>\nHY2_PORT=<HY2_PORT>\n' > /opt/lorely/3x-ui/.env
```

где `<DOMAIN_NS>` — домен для подключений, тот же, что в A-записи, `<PANEL_PORT>` — порт панели, `<SUB_PORT>` — порт подписок, `<HY2_PORT>` — порт Hysteria2.

Порты подписок и Hysteria2 потом указываются в панели при настройке, значения должны совпадать с `.env`.

### 3. Подключить и запустить

```bash
cd /opt/lorely
grep -qx '  - 3x-ui/compose.yml' docker-compose.yml || echo '  - 3x-ui/compose.yml' >> docker-compose.yml
docker compose up -d
```

Назначить панели порт из `.env` и перезапустить её:

```bash
docker exec 3xui /app/x-ui setting -port <PANEL_PORT>
docker restart 3xui
```

## Проверка

```bash
docker compose ps 3xui stub-site
ss -tulpn | grep -E ':(<PANEL_PORT>|<SUB_PORT>|<HY2_PORT>)\b'
```

Контейнеры `3xui` и `stub-site` в состоянии `Up`, порты открыты.

После установки на VPS доступно:

| Что | Где |
|---|---|
| панель 3x-ui | `http://<DOMAIN_NS>:<PANEL_PORT>` (после выпуска сертификата — `https://`), логин и пароль по умолчанию `admin` — сменить первым делом, см. [Настройка](#настроика) |
| подписки клиентов | порт `<SUB_PORT>` |
| VLESS + TLS | `<DOMAIN_NS>:443`, через [Traefik](./traefik) |
| Hysteria2 | порт `<HY2_PORT>/udp` |

VLESS, Hysteria2 и подписки заработают после настройки подключений и клиентов в панели.

## Настройка

### 1. Выпустить сертификат

Сертификат для домена выпускается через Cloudflare: так не нужен свободный порт `80`, его занимает Traefik.

Создать токен Cloudflare: [API Tokens](https://dash.cloudflare.com/profile/api-tokens) → **Create Token** → шаблон **Edit zone DNS** → в **Zone Resources** выбрать `Include` → `Specific zone` → свой домен. Токен сохранить в Bitwarden.

Открыть меню 3x-ui на VPS:

```bash
docker exec -it 3xui x-ui
```

Выбрать пункт `Cloudflare SSL Certificate` и ответить на вопросы:

| Вопрос | Ответ |
|---|---|
| Do you confirm the information and wish to proceed? | `y` |
| Input your domain here | `<DOMAIN_NS>` |
| Are you using a Cloudflare API Token or Global API Key? | `t` |
| Input your token here | `<CF_TOKEN>` |
| Would you like to modify --reloadcmd for ACME? | `y`, затем `1` (`Preset: systemctl reload nginx ; x-ui restart`) |
| Would you like to set this certificate for the panel? | `y` |

где `<DOMAIN_NS>` — домен для подключений, `<CF_TOKEN>` — токен Cloudflare.

Сертификат появится в `/opt/lorely/3x-ui/cert/<DOMAIN_NS>/`: файлы `fullchain.pem` и `privkey.pem`. Продлевается он сам.

### 2. Защитить панель

Панель открыта в интернет, поэтому вход защищается паролем и путём, который знаешь только ты.

Открыть `https://<DOMAIN_NS>:<PANEL_PORT>`, войти с логином и паролем `admin`.

где `<DOMAIN_NS>` — домен для подключений, `<PANEL_PORT>` — порт панели.

В **Panel Settings**:
- **Authentication** — задать новый логин и сложный пароль. Сохранить их в Bitwarden.
- **General** → **URI Path** — задать случайный путь, например `/k7Rm2pXq/`. Сохранить его в Bitwarden вместе с паролем и портом.

Сохранить настройки и перезапустить панель. После этого панель открывается по адресу `https://<DOMAIN_NS>:<PANEL_PORT>/<PANEL_PATH>/`.

где `<DOMAIN_NS>` — домен для подключений, `<PANEL_PORT>` — порт панели, `<PANEL_PATH>` — путь панели.

### 3. Создать подключения

Создаются два подключения: VLESS и Hysteria2. Для каждого: **Inbounds** → **Add Inbound**, поля по вкладкам. Всё, что не указано, оставить как есть.

::::tabs
== VLESS

1. Вкладка **Basics**:
   - **Remark** — `<FLAG> <VPS_NAME> VLESS TLS`: название подключения, которое клиенты видят в приложении;
   - **Protocol** — `vless`;
   - **Port** — `443`.
2. Вкладка **Stream**:
   - **Transmission** — `RAW`.
3. Вкладка **Security**:
   - **Security** — `TLS`;
   - **uTLS** — `firefox`;
   - **ALPN** — только `http/1.1`;
   - нажать **Set Cert from Panel**: подставятся пути к сертификату из шага 1.
4. Вкладка **Protocol** (поле появляется после выбора TLS):
   - **Fallbacks** — нажать **Add fallback**, в **Dest** указать `stub-site:80`. Так всё, что не является подключением VLESS, например браузер, получает сайт-заглушку.
5. Нажать **Save Changes**.

где `<FLAG>` — флаг страны VPS, `<VPS_NAME>` — имя сервера, например `🇳🇱 NL-1 VLESS TLS`.

== Hysteria2

1. Вкладка **Basics**:
   - **Remark** — `<FLAG> <VPS_NAME> Hysteria2`;
   - **Protocol** — `hysteria`;
   - **Port** — `<HY2_PORT>` из `.env`.
2. Вкладка **Stream** (версия `2` выставляется сама):
   - **Masquerade** — включить, **Type** `default (404 page)`: на посторонние запросы сервер отвечает страницей 404, как обычный веб-сервер;
   - **UDP Masks** — удалить все, они создаются по умолчанию;
   - **QUIC Params** — включить, **Congestion** `BBR`: скорость выше на каналах с потерями.
3. Вкладка **Security**:
   - **Security** — `TLS`;
   - **SNI** — `<DOMAIN_NS>`;
   - **uTLS** — `firefox`;
   - **ALPN** — `h3`, `h2`, `http/1.1`;
   - нажать **Set Cert from Panel**.
4. Нажать **Save Changes**.

где `<FLAG>` — флаг страны VPS, `<VPS_NAME>` — имя сервера, например `🇳🇱 NL-1 Hysteria2`, `<DOMAIN_NS>` — домен для подключений, `<HY2_PORT>` — порт Hysteria2.

::::

### 4. Настроить подписки

**Panel Settings** → **Subscription**, поля по вкладкам. Всё, что не указано, оставить как есть.

1. Вкладка **General**:
   - **Subscription Service** — включить;
   - **Listen Port** — `<SUB_PORT>` из `.env`.
2. Вкладка **Information**:
   - **Encode** — включить;
   - **Remark Template** — шаблон названия подключения в приложении: подключение, остаток трафика и дней:

     ```text
     {{INBOUND}}|📊{{TRAFFIC_LEFT}}|⏳{{DAYS_LEFT}}D
     ```

   - **Update Intervals** — `12`.
3. Вкладка **Certificates**:
   - **Public Key Path** — `/root/cert/<DOMAIN_NS>/fullchain.pem`;
   - **Private Key Path** — `/root/cert/<DOMAIN_NS>/privkey.pem`.
4. Нажать **Save**, затем **Restart Panel**.

где `<SUB_PORT>` — порт подписок, `<DOMAIN_NS>` — домен для подключений.

## Добавить клиента

Клиент — один человек со всеми его устройствами: роутером, телефоном, ноутбуком, планшетом. Роутер входит в клиента хозяина площадки. Устройства одного клиента различаются только токенами в [сервисе подписок](./sub-hub).

Клиент подключается сразу к VLESS и Hysteria2: так одна подписка отдаёт оба подключения. На всех VPS заводятся одни и те же клиенты с одинаковыми именами.

1. **Clients** → **Add Clients**.
2. Вкладка **Basics**:
   - **Email** — `<CLIENT_NAME>`;
   - **Attached inbounds** — выбрать подключения VLESS и Hysteria2.
3. Нажать **Save**.

где `<CLIENT_NAME>` — имя человека латиницей, например `ivan`.

Остальные поля оставить как есть: лимитов трафика, устройств и срока у нас нет. Ключи и Subscription ID на вкладке **Credentials** создаются сами.

## Файлы

Файлы компонента лежат в репозитории в [`docs/_assets/deploy/vps/3x-ui/`](https://github.com/DevMarty/lorely/tree/main/docs/_assets/deploy/vps/3x-ui), на VPS — в `/opt/lorely/3x-ui/`.

::: details Содержимое файлов

`compose.yml`:

<<< @/_assets/deploy/vps/3x-ui/compose.yml

`stub/index.html`:

<<< @/_assets/deploy/vps/3x-ui/stub/index.html

:::
