import { HomeLayout } from '@vezham/docs-react/layouts/home'
import { localizedUrl } from '@vezham/start/runtime/docs'

import { i18n } from '@app/docs'
import beta from '@config/beta.json'
import { baseOptions } from '@config/layout'
import type { Locale } from '@generated/vx'

const topics = [
  [
    '',
    'Get started',
    'Install Panel and find it in the menu bar.',
    'M12 3v12m-5-5 5 5 5-5M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4'
  ],
  [
    '/displays',
    'Display and sound',
    'Adjust each screen and set up media keys.',
    'M4 4h16q2 0 2 2v9q0 2-2 2H4q-2 0-2-2V6q0-2 2-2ZM9 21h6m-3-4v4'
  ],
  [
    '/link',
    'Link two Macs',
    'Pair Macs, share input and send files.',
    'M9 14a5 5 0 0 0 7 0l4-4a5 5 0 0 0-7-7l-2 2m4 5a5 5 0 0 0-7 0l-4 4a5 5 0 0 0 7 7l2-2'
  ],
  [
    '/pulse',
    'Read Pulse',
    'Understand activity, battery and network speed.',
    'M2 12h4l3-9 5 18 3-12 2 3h3'
  ],
  [
    '/clean',
    'Review storage with Clean',
    'Preview a scan and decide what to remove.',
    'M10 5Q9 14 2 14q7 0 8 8 1-8 8-8-7 0-8-9ZM19 2v6m-3-3h6'
  ],
  [
    '/privacy',
    'Permissions and removal',
    'Manage access, stop sharing or remove Panel.',
    'M12 2 3 6v5c0 5 4 9 9 11 5-2 9-6 9-11V6ZM8 12l3 3 5-6'
  ]
] as const

export const DocsHome = ({
  locale = i18n.defaultLanguage
}: {
  locale?: Locale
}) => {
  return (
    <HomeLayout {...baseOptions(locale)}>
      <main className="panel-guides">
        <header>
          <div>
            <img src="/panel.png" alt="" width={72} height={72} />
            <h1>
              Panel <span>User Guide</span>
            </h1>
            <p>Apple silicon · macOS 26 or later</p>
            <p className="panel-downloads">
              <a href={beta.download}>
                <svg
                  width="18"
                  height="18"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  aria-hidden="true">
                  <path d="M12 3v12m-5-5 5 5 5-5M4 16v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3" />
                </svg>
                Download beta
              </a>
              <a href={beta.notes}>
                Release notes <span aria-hidden="true">↗</span>
              </a>
            </p>
          </div>
          <picture>
            <source
              media="(max-width: 42rem)"
              srcSet="/screenshots/controls.webp"
              width={852}
              height={1144}
            />
            <img
              src="/screenshots/hero.webp"
              alt="Panel on a MacBook Air with sound, display and device controls."
              width={2400}
              height={1280}
              fetchPriority="high"
            />
          </picture>
        </header>
        <nav aria-label="Guides">
          {topics.map(([path, title, summary, symbol]) => (
            <a key={title} href={localizedUrl(i18n, locale, '/docs' + path)}>
              <svg
                width="32"
                height="32"
                aria-hidden="true"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.7"
                strokeLinecap="round"
                strokeLinejoin="round">
                <path d={symbol} />
              </svg>
              <strong>{title}</strong>
              <span>{summary}</span>
            </a>
          ))}
        </nav>
        <p className="panel-contact">
          <a href="mailto:developers@vezham.com?subject=Panel%20support">
            Get help
          </a>
          <a href="mailto:developers@vezham.com?subject=Panel%20beta%20feedback">
            Send beta feedback
          </a>
        </p>
      </main>
    </HomeLayout>
  )
}
