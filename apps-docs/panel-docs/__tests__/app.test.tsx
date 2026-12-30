import { RouterProvider, createMemoryHistory } from '@tanstack/react-router'
import { render, waitFor } from '@testing-library/react'

import { createRouter } from '@vezham/start/router/tanstack'

import { vxI18n } from '../src/generated/vx'
import { routeTree } from '../src/routeTree.gen'

const renderApp = async (path = '/') => {
  const router = createRouter({
    history: createMemoryHistory({
      initialEntries: [path]
    }),
    routeTree
  })

  await router.load()

  return render(<RouterProvider router={router} />, { container: document })
}

describe('App', () => {
  it('uses the configured default language for the document', async () => {
    await renderApp()

    await waitFor(() =>
      expect(document.documentElement.lang).toBe(vxI18n.defaultLanguage)
    )
  })

  it('shows the six Panel guides', async () => {
    const { baseElement } = await renderApp()

    await waitFor(() =>
      expect(
        baseElement.querySelectorAll('nav[aria-label="Guides"] a')
      ).toHaveLength(6)
    )
  })

  it('offers wide and portrait Air captures on the guide home page', async () => {
    const { baseElement } = await renderApp()
    const picture = baseElement.querySelector('.panel-guides picture')
    expect(picture?.querySelector('img')?.getAttribute('src')).toBe(
      '/screenshots/hero.webp'
    )
    expect(picture?.querySelector('source')?.getAttribute('srcset')).toBe(
      '/screenshots/controls.webp'
    )
  })

  it('should mount app shell container', async () => {
    const { baseElement } = await renderApp()

    await waitFor(() =>
      expect(baseElement.querySelector('.vx-app')).toBeTruthy()
    )
  })
})
