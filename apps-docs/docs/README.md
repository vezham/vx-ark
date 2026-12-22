# Vezham Apple Docs

From the workspace root, run `pnpm nx dev docs` and open `/docs`. Ark's guides and integration notes are under `/docs/ark`.

The Ark product page lives at `/docs/apps/ark`. Edit it in [src/pages/ark](src/pages/ark/index.tsx). The Mac download uses `macVersion` to point to a published DMG. Update it when a new [GitHub release](https://github.com/vezham/vx-ark/releases) is ready.

Edit the guides in `content/docs`. Run `pnpm nx build docs` to verify a production build.
