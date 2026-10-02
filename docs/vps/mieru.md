# Mieru

Прокси Mieru — ещё один способ [обхода блокировок](/network/bypass).

## Требования

- **Базовая установка** на VPS — [Базовая установка](./base).
- **Копия репозитория Lorely** на компьютере.

## Установка

### 1. Скопировать файлы

С компьютера:

```bash
scp -r <REPO>/docs/_assets/deploy/vps/mieru root@<VPS_IP>:/opt/lorely/
```

где `<REPO>` — папка с копией репозитория Lorely, `<VPS_IP>` — адрес VPS.

Повторный запуск обновляет файлы. То, что создано на сервере, остаётся.

### 2. Создать конфигурацию с первым пользователем

На VPS скопировать шаблон и открыть его:

```bash
cp -n /opt/lorely/mieru/config/mita.json.example /opt/lorely/mieru/config/mita.json
nano /opt/lorely/mieru/config/mita.json
```

`-n` не даёт затереть уже настроенный файл, если шаг выполняется повторно.

В шаблоне уже есть блок первого пользователя. Заменить в нём `<MIERU_USER>` на имя пользователя, удобно по человеку и устройству, например `ivan_phone`, а `<MIERU_PASSWORD>` — на пароль.

::: warning
Шаблон лежит в открытом репозитории. Если не заменить плейсхолдеры, Mieru запустится с пользователем, имя и пароль которого известны всем.
:::

Следующих пользователей можно добавить сразу или потом — см. [Добавить пользователя](#добавить-пользователя).

### 3. Подключить и запустить

```bash
cd /opt/lorely
grep -qx '  - mieru/compose.yml' docker-compose.yml || echo '  - mieru/compose.yml' >> docker-compose.yml
docker compose up -d
```

## Проверка

```bash
docker compose ps mieru
docker exec mieru mita status
```

Контейнер `mieru` в состоянии `Up`, `mita status` выводит `RUNNING`. Если `STOPPED`, в конфигурации нет пользователей или в ней ошибка — причина в логе:

```bash
docker logs --tail 20 mieru
```

## Добавить пользователя

::: warning
В `mita.json` лежат пароли пользователей. Файл хранится только на сервере и в его бэкапе, в репозиторий он не попадает.
:::

### 1. Придумать пароль

```bash
tr -dc A-Za-z0-9 < /dev/urandom | head -c 16; echo
```

### 2. Добавить пользователя в конфигурацию

```bash
nano /opt/lorely/mieru/config/mita.json
```

В список `users` добавить блок с именем и паролем. Блоки разделяются запятой, после последнего запятой нет:

```json
"users": [
  { "name": "ivan_phone", "password": "..." },
  { "name": "<MIERU_USER>", "password": "<MIERU_PASSWORD>" }
]
```

где `<MIERU_USER>` — имя пользователя, удобно по человеку и устройству, например `ivan_keenetic`; `<MIERU_PASSWORD>` — пароль из шага 1.

### 3. Перезапустить Mieru

```bash
cd /opt/lorely
docker compose restart mieru
```

Новые пользователи применяются только при запуске. При перезапуске на пару секунд обрываются подключения всех пользователей Mieru на этом VPS.

## Изменить или удалить пользователя

Открыть `mita.json`, поправить или удалить блок пользователя и перезапустить Mieru, как в шаге 3 раздела [Добавить пользователя](#добавить-пользователя).

## Порты и mtu

Порты менять, только если диапазона `2999-3050` не хватает или нужны другие. Поменять диапазон в двух местах одинаково: `portRange` в `mita.json` и `ports` в `compose.yml`. Иначе Docker не пропустит подключения к портам, которых нет в `compose.yml`. `compose.yml` приходит из репозитория, поэтому порты нужно поменять и там: иначе повторное копирование файлов вернёт старые. Вместо диапазона можно указать один порт: `"port": 2999`.

`mtu` влияет только на подключения по UDP. У нас `TCP`, поэтому значение можно оставить как есть. Если перейти на UDP и подключения рвутся, уменьшить `mtu`, но не ниже `1280`.

После изменений перезапустить Mieru: `docker compose up -d mieru` в `/opt/lorely`.

## Файлы

Файлы компонента лежат в репозитории в [`docs/_assets/deploy/vps/mieru/`](https://github.com/DevMarty/lorely/tree/main/docs/_assets/deploy/vps/mieru), на VPS — в `/opt/lorely/mieru/`.

::: details Содержимое файлов

`compose.yml`:

<<< @/_assets/deploy/vps/mieru/compose.yml

`config/mita.json.example`:

<<< @/_assets/deploy/vps/mieru/config/mita.json.example{json}

:::
