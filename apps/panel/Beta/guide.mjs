import { marked } from 'marked'
import { readFileSync } from 'node:fs'
import { parse } from 'yaml'

// vx-bot/NOTE: The offline ZIP uses the same Markdown as the React docs app.
const dir = new URL(
  '../../../apps-docs/panel-docs/content/docs/',
  import.meta.url
)
const read = file => readFileSync(new URL(file, dir), 'utf8')
const metadata = JSON.parse(read('meta.json'))
if (!Array.isArray(metadata?.pages) || !metadata.pages.length) {
  throw new Error('Panel guide metadata must list the chapters in pages')
}
const guides = metadata.pages
  .filter(slug => slug !== 'openapi')
  .map(slug => {
    if (typeof slug !== 'string' || !/^[a-z-]+$/.test(slug)) {
      throw new Error('Expected a guide slug')
    }
    const source = read(slug + '.mdx')
    const match = /^---\r?\n([\s\S]*?)\r?\n---\r?\n([\s\S]*)$/.exec(source)
    if (!match) throw new Error('Missing guide metadata in ' + slug)
    const { title } = parse(match[1])
    // vx-bot/NOTE: Keep the guide usable from file URLs with no docs server.
    const body = marked
      .parse(match[2], { async: false })
      .replaceAll('src="/screenshots/', 'src="')
    return { slug, title, body }
  })
process.stdout.write(JSON.stringify(guides))
