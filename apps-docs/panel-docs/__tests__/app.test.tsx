import { RouterProvider, createMemoryHistory } from '@tanstack/react-router'
import { render, waitFor } from '@testing-library/react'

import { createRouter } from '@vezham/start/router/tanstack'

import beta from '../src/config/beta.json'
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

  it('links to the published beta and release notes from the guide home', async () => {
    const { baseElement } = await renderApp()
    const links = baseElement.querySelectorAll('.panel-downloads a')
    expect(Array.from(links, link => link.getAttribute('href'))).toEqual([
      beta.download,
      beta.notes
    ])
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

  it('opens support and feedback drafts with only a subject', async () => {
    const { baseElement } = await renderApp()
    const links = baseElement.querySelectorAll('.panel-contact a')
    expect(Array.from(links, link => link.getAttribute('href'))).toEqual([
      'mailto:developers@vezham.com?subject=Panel%20support',
      'mailto:developers@vezham.com?subject=Panel%20beta%20feedback'
    ])
  })

  it('should mount app shell container', async () => {
    const { baseElement } = await renderApp()

    await waitFor(() =>
      expect(baseElement.querySelector('.vx-app')).toBeTruthy()
    )
  })
})
