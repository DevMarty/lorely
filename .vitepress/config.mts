import { defineConfig, type MarkdownRenderer } from 'vitepress'
import { groupIconMdPlugin, groupIconVitePlugin } from 'vitepress-plugin-group-icons'
import { tabsMarkdownPlugin } from 'vitepress-plugin-tabs'

const media = '/_assets/media/'

function mediaPaths(md: MarkdownRenderer) {
  const toRelative = (src: string, relativePath: string) =>
    '../'.repeat(relativePath.split('/').length - 1) + src.slice(1)

  const renderImage = md.renderer.rules.image!
  md.renderer.rules.image = (tokens, idx, options, env, self) => {
    const src = tokens[idx].attrGet('src') ?? ''
    if (src.startsWith(media)) tokens[idx].attrSet('src', toRelative(src, env.relativePath))
    return renderImage(tokens, idx, options, env, self)
  }

  for (const rule of ['html_block', 'html_inline'] as const) {
    const renderHtml = md.renderer.rules[rule]!
    md.renderer.rules[rule] = (tokens, idx, options, env, self) =>
      renderHtml(tokens, idx, options, env, self).replace(
        /src="(\/_assets\/media\/[^"]+)"/g,
        (_, src) => `src="${toRelative(src, env.relativePath)}"`,
      )
  }
}

export default defineConfig({
  srcDir: 'docs',
  srcExclude: ['_assets/**'],
  lang: 'ru-RU',
  title: 'Lorely',
  description: 'Документация домашней и внешней инфраструктуры',
  lastUpdated: true,

  head: [['link', { rel: 'icon', type: 'image/svg+xml', href: '/logo.svg' }]],

  themeConfig: {
    logo: { src: '/logo.svg', width: 24, height: 24 },

    socialLinks: [{ icon: 'github', link: 'https://github.com/DevMarty/lorely' }],

    sidebar: [
      {
        text: 'Обзор',
        collapsed: false,
        items: [
          { text: 'Lorely', link: '/' },
          { text: 'Соглашения', link: '/conventions' },
        ],
      },
      {
        text: 'Сеть',
        collapsed: false,
        items: [
          { text: 'Обзор', link: '/network/' },
          { text: 'Обход блокировок', link: '/network/bypass' },
          { text: 'Семейная сеть', link: '/network/family-network' },
        ],
      },
      {
        text: 'Роутеры',
        collapsed: false,
        items: [
          { text: 'Обзор', link: '/routers/' },
          { text: 'Свой GPON-терминал', link: '/routers/gpon' },
          { text: 'Entware', link: '/routers/entware' },
          { text: 'AWG Manager', link: '/routers/awg-manager' },
          { text: 'Семейная сеть', link: '/routers/family-network' },
        ],
      },
      {
        text: 'VPS',
        collapsed: false,
        items: [
          { text: 'Обзор', link: '/vps/' },
          { text: 'Базовая установка', link: '/vps/base' },
          { text: 'Traefik', link: '/vps/traefik' },
          { text: '3x-ui', link: '/vps/3x-ui' },
          { text: 'Mieru', link: '/vps/mieru' },
          { text: 'Cloudflare WARP', link: '/vps/warp' },
          { text: 'Amnezia', link: '/vps/amnezia' },
          { text: 'Сервис подписок', link: '/vps/sub-hub' },
          { text: 'Хаб семейной сети', link: '/vps/family-hub' },
          { text: 'GPT для Алисы', link: '/vps/alice-gpt' },
        ],
      },
      {
        text: 'Устройства',
        collapsed: false,
        items: [
          { text: 'Обзор', link: '/devices/' },
          { text: 'AmneziaWG', link: '/devices/amneziawg' },
          { text: 'VLESS', link: '/devices/vless' },
        ],
      },
      {
        text: 'Домашний сервер',
        collapsed: false,
        items: [
          { text: 'Обзор', link: '/home-server/' },
          { text: 'Proxmox', link: '/home-server/proxmox' },
          { text: 'Хранилище', link: '/home-server/storage' },
          { text: 'Home Assistant', link: '/home-server/home-assistant' },
        ],
      },
      {
        text: 'Бэкапы',
        collapsed: false,
        items: [
          { text: 'Обзор', link: '/backup/' },
          {
            text: 'Домашний сервер',
            items: [
              { text: 'VM и контейнеры', link: '/backup/home-server/vms' },
              { text: 'Копия в облако', link: '/backup/home-server/cloud' },
            ],
          },
          {
            text: 'Роутер',
            items: [
              { text: 'Настройки Keenetic', link: '/backup/router/keenetic' },
              { text: 'AWG Manager', link: '/backup/router/awg-manager' },
            ],
          },
          { text: 'VPS', link: '/backup/vps' },
        ],
      },
    ],

    search: {
      provider: 'local',
      options: {
        translations: {
          button: { buttonText: 'Поиск', buttonAriaLabel: 'Поиск' },
          modal: {
            noResultsText: 'Ничего не найдено по запросу',
            resetButtonTitle: 'Сбросить',
            displayDetails: 'Подробнее',
            backButtonTitle: 'Назад',
            footer: {
              selectText: 'выбрать',
              navigateText: 'перейти',
              closeText: 'закрыть',
            },
          },
        },
      },
    },

    outline: { level: [2, 3], label: 'На этой странице' },
    docFooter: { prev: 'Назад', next: 'Далее' },
    lastUpdated: { text: 'Обновлено' },
    returnToTopLabel: 'Наверх',
    sidebarMenuLabel: 'Меню',
    darkModeSwitchLabel: 'Тема',
    lightModeSwitchTitle: 'Светлая тема',
    darkModeSwitchTitle: 'Тёмная тема',
    langMenuLabel: 'Язык',
    notFound: {
      title: 'Страница не найдена',
      quote: 'Возможно, её переместили или она ещё не написана.',
      linkText: 'На главную',
    },
  },

  markdown: {
    config(md) {
      md.use(groupIconMdPlugin, { titleBar: { includeSnippet: true } })
      md.use(mediaPaths)
      md.use(tabsMarkdownPlugin)
    },
    container: {
      tipLabel: 'Совет',
      warningLabel: 'Внимание',
      dangerLabel: 'Опасно',
      infoLabel: 'Инфо',
      detailsLabel: 'Подробнее',
    },
  },

  vite: {
    publicDir: '../.vitepress/public',
    plugins: [
      groupIconVitePlugin({
        customIcon: {
          docker: 'vscode-icons:file-type-docker2',
          compose: 'vscode-icons:file-type-docker2',
          bash: 'vscode-icons:file-type-shell',
          zsh: 'vscode-icons:file-type-shell',
          powershell: 'vscode-icons:file-type-powershell',
          windows: 'logos:microsoft-windows-icon',
        },
      }),
    ],
  },
})
