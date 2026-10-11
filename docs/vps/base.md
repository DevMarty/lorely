# Базовая установка

Подготовка VPS: вход по SSH-ключу, система и BBR, Docker, межсетевой экран и каталог `/opt/lorely`, в который ставятся компоненты.

## Как устроено

Все сервисы VPS работают в Docker и собраны в `/opt/lorely`. Каждый компонент — отдельная папка со своим `compose.yml` и своим `.env`, а общий `docker-compose.yml` только перечисляет подключённые компоненты:

```text
/opt/lorely/
├── docker-compose.yml     список компонентов (include)
├── traefik/
├── 3x-ui/
├── mieru/
├── family-hub/          только на VPS с хабом семейной сети
├── sub-hub/             только на VPS с сервисом подписок
└── alice-gpt/           только на VPS с навыком Алисы
```

Так на каждый VPS ставится ровно то, что на нём нужно: компонент добавляется своей страницей и одной строкой в `docker-compose.yml`.

## Требования

- **VPS с Ubuntu** и паролем `root`, который выдал провайдер.
- **Компьютер** с терминалом: на macOS — Терминал, на Windows — PowerShell.

## Установка

### 1. Настроить вход по SSH-ключу

Вход по паролю круглосуточно перебирают боты. После этого шага на VPS можно зайти только с компьютера, на котором лежит ключ.

Если на компьютере ещё нет SSH-ключа, создать его:

```bash
ssh-keygen -t ed25519
```

На все вопросы можно нажать Enter. Если задать парольную фразу, сохранить её в Bitwarden.

Скопировать открытый ключ на VPS. SSH спросит пароль `root` от провайдера:

::::tabs key:os
== macOS

```bash
ssh-copy-id root@<VPS_IP>
```

где `<VPS_IP>` — адрес VPS.

== Windows

```powershell
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh root@<VPS_IP> "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
```

где `<VPS_IP>` — адрес VPS.

::::

Если на VPS заходят с нескольких компьютеров, скопировать ключ с каждого.

Подключиться к VPS — пароль больше не спрашивается:

```bash
ssh root@<VPS_IP>
```

где `<VPS_IP>` — адрес VPS.

::: warning
Не закрывать это окно, пока вход не проверен в новом: если что-то пойдёт не так, через него можно будет вернуть вход по паролю.
:::

Запретить вход по паролю:

```bash
printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin prohibit-password\n' > /etc/ssh/sshd_config.d/00-lorely.conf
sshd -t && systemctl reload ssh
```

Файл называется с `00`, чтобы его настройки применялись раньше остальных файлов в `sshd_config.d`: SSH берёт первое найденное значение.

В новом окне терминала проверить, что вход по ключу работает:

```bash
ssh root@<VPS_IP>
```

где `<VPS_IP>` — адрес VPS.

Если войти не получилось, в первом окне удалить файл и перезапустить SSH:

```bash
rm /etc/ssh/sshd_config.d/00-lorely.conf
systemctl reload ssh
```

### 2. Подготовить систему

Обновить систему и поставить нужные утилиты:

```bash
apt update && apt upgrade -y
apt install -y curl nano dnsutils jq ufw git
```

Включить BBR — алгоритм управления скоростью TCP. С ним соединения через VPN намного быстрее на дальних каналах с потерями, например на мобильном интернете; по умолчанию в Ubuntu стоит `cubic`:

```bash
printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' > /etc/sysctl.d/99-bbr.conf
sysctl --system
```

### 3. Установить Docker

```bash
curl -fsSL https://get.docker.com -o get-docker.sh
sh get-docker.sh
```

### 4. Включить межсетевой экран

::: warning
Порты контейнеров Docker `ufw` не закрывает: Docker пропускает их своими правилами в обход `ufw`. `ufw` защищает только то, что работает на самом сервере, — например SSH. Порт контейнера закрывается только в его `compose.yml`.
:::

Разрешить SSH и включить `ufw`:

```bash
ufw allow 22/tcp
ufw --force enable
```

### 5. Создать каталог стека

```bash
mkdir -p /opt/lorely
printf 'include:\n' > /opt/lorely/docker-compose.yml
```

## Проверка

```bash
docker compose version
ufw status
sysctl net.ipv4.tcp_congestion_control
```

Первая команда выводит версию Docker Compose, вторая — `Status: active` и разрешение для `22/tcp`, третья — `bbr`.

Проверить, что Docker скачивает образы и запускает контейнеры:

```bash
docker run --rm hello-world
```

В выводе должна быть строка `Hello from Docker!`. Тестовый образ после проверки удалить:

```bash
docker rmi hello-world
```

## Обновление

Если в репозитории изменились файлы компонента, сначала скопировать их заново — первым шагом на странице компонента.

Скачать новые версии образов, пересобрать собственные и перезапустить изменившиеся контейнеры:

```bash
cd /opt/lorely
docker compose pull
docker compose up -d --build
```
