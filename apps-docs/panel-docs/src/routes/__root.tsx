import { createRootRoute } from '@tanstack/react-router'

import {
  createRootComponent,
  redirectDefaultLocale
} from '@vezham/start/tanstack-docs'

import { i18n } from '@app/docs'
import { tanstackHead } from '@generated/vx'

export const Route = createRootRoute({
  beforeLoad: ({ location }) => redirectDefaultLocale(i18n, location),
  head: () => ({
    ...tanstackHead,
    links: [
      { rel: 'icon', href: '/panel.png' },
      { rel: 'apple-touch-icon', href: '/panel.png' }
    ]
  }),
  component: createRootComponent({ i18n })
})
