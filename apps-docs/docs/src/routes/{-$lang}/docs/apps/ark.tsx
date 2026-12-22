import { createFileRoute } from '@tanstack/react-router'

import {
  localizedRouteParam,
  normalizeLocale
} from '@vezham/start/runtime/docs'

import { i18n } from '@app/docs'
import { vxCore } from '@generated/vx'
import ArkPage from '@pages/ark'

const title = 'Ark Browser for Mac, iPhone and iPad | Vezham'
const description =
  'Explore Ark, a native browser with Spaces, pinned tabs, Split View and instant link previews. Download the Mac beta or explore the project on GitHub.'
const url = new URL('/docs/apps/ark', vxCore.url).href
const image = new URL(
  '/preview/ark/mac/features/pinned-split-view.png',
  vxCore.url
).href

const RouteComponent = () => {
  const { lang } = Route.useParams()

  return (
    <ArkPage lang={localizedRouteParam(i18n, normalizeLocale(i18n, lang))} />
  )
}

export const Route = createFileRoute('/{-$lang}/docs/apps/ark')({
  component: RouteComponent,
  head: () => ({
    meta: [
      { title },
      { name: 'description', content: description },
      { property: 'og:title', content: title },
      { property: 'og:description', content: description },
      { property: 'og:image', content: image },
      { property: 'og:url', content: url },
      { name: 'twitter:title', content: title },
      { name: 'twitter:description', content: description },
      { name: 'twitter:image', content: image },
      { name: 'twitter:url', content: url }
    ],
    links: [{ rel: 'canonical', href: url }]
  })
})
