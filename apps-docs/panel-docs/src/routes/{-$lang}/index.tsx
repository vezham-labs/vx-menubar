import { createFileRoute } from '@tanstack/react-router'

import { normalizeLocale } from '@vezham/start/runtime/docs'

import { i18n } from '@app/docs'
import { DocsHome } from '@pages/home'

const RouteComponent = () => {
  const { lang } = Route.useParams()

  return <DocsHome locale={normalizeLocale(i18n, lang)} />
}

export const Route = createFileRoute('/{-$lang}/')({
  component: RouteComponent
})
