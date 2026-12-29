import type { BaseLayoutProps } from '@vezham/docs-react/layouts/shared'
import { localizedUrl } from '@vezham/start/runtime/docs'

import { i18n } from '@app/docs'
import type { Locale } from '@generated/vx'

export const baseOptions = (
  locale: Locale = i18n.defaultLanguage
): BaseLayoutProps => ({
  nav: {
    title: (
      <span className="inline-flex items-center gap-2 font-semibold">
        <img src="/panel.png" alt="" width={32} height={32} />
        Panel Docs
      </span>
    ),
    url: localizedUrl(i18n, locale, '/')
  },
  links: [
    {
      text: 'User guide',
      url: localizedUrl(i18n, locale, '/docs'),
      active: 'nested-url'
    }
  ]
})
