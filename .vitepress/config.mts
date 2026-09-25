import { defineConfig } from 'vitepress'

export default defineConfig({
  srcDir: 'docs',
  lang: 'ru-RU',
  title: 'Lorely',
  description: 'Документация домашней и внешней инфраструктуры',
  lastUpdated: true,

  themeConfig: {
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
    container: {
      tipLabel: 'Совет',
      warningLabel: 'Внимание',
      dangerLabel: 'Опасно',
      infoLabel: 'Инфо',
      detailsLabel: 'Подробнее',
    },
  },
})
