import Theme from 'vitepress/theme'
import { enhanceAppWithTabs } from 'vitepress-plugin-tabs/client'
import 'virtual:group-icons.css'
import './custom.css'

export default {
  extends: Theme,
  enhanceApp({ app }) {
    enhanceAppWithTabs(app)
  },
}
