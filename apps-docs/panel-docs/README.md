# Panel Docs

The Panel user guide is a React and TanStack Start app generated with `pnpm nx g @vx-cli/react:app-doc panel-docs --category=doc --cdnHost=self`. Its source lives in [content/docs](content/docs). The beta site also compiles those English chapters into a single offline guide. Keep chapter bodies in Markdown so both readers can use them.

Run from the workspace root.

```sh
pnpm nx run panel-docs:build
pnpm nx run panel-docs:dev
pnpm nx run panel-docs:test
pnpm nx run panel-docs:typecheck
```

The build generates metadata, route types, social images, search and text exports. It prerenders the site in `.output/public`. For a production preview on this Mac, run `HOST=127.0.0.1 PORT=42761 node apps-docs/panel-docs/.output/server/index.mjs` from the workspace root. Static hosts need the generated SPA fallback to `_shell.html`. The home page and [beta website](../../apps/panel/README.md#direct-download-beta) use the published GitHub URLs in [beta.json](src/config/beta.json). For a new beta, update its links and SHA-256 together with the Markdown links in [Get started](content/docs/index.mdx). The beta website build checks them against the signed archive. Panel Docs does not host a copy of the app. The guide uses real MacBook Air screenshots from [public/screenshots](public/screenshots), shared with the offline guide and beta site. Capture the native menu over the [desktop artwork](../../apps/panel/Beta/desktop.svg) with isolated preferences. Exclude saved Macs, pairing keys, process names and personal files.
