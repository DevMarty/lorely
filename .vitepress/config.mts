import { defineConfig } from 'vitepress'
import { groupIconMdPlugin, groupIconVitePlugin } from 'vitepress-plugin-group-icons'

export default defineConfig({
  srcDir: 'docs',
  lang: 'ru-RU',
  title: 'Lorely',
  description: 'Документация домашней и внешней инфраструктуры',
  lastUpdated: true,

  head: [['link', { rel: 'icon', type: 'image/svg+xml', href: '/logo.svg' }]],

  themeConfig: {
    logo: { src: '/logo.svg', width: 24, height: 24 },

    socialLinks: [{ icon: 'github', link: 'https://github.com/DevMarty/lorely' }],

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
