import { Link } from '@tanstack/react-router'
import { useState } from 'react'

import {
  ArrowDown,
  ArrowRightUp,
  ArrowUp,
  HamburgerMenu
} from '@vezham/icons-react'
import {
  Accordion,
  Button,
  Popover,
  Tabs,
  buttonVariants
} from '@vezham/react-v3'
import { ShortcutKey } from '@vezham/react/shortcut-key'

import type { Locale } from '@generated/vx'

import './ark.css'
import { BrowserPreview } from './browser-preview'
import { AppleMark, ArkWordmark, GitHubMark } from './marks'

type Props = {
  lang?: Locale
}

const repository = 'https://github.com/vezham/vx-ark'
const macVersion = '1.1.58'
const macDownload = `${repository}/releases/download/v${macVersion}/Ark-${macVersion}.dmg`

const DownloadLink = () => (
  <a
    href={macDownload}
    className={buttonVariants({ className: 'ark-site__download', size: 'lg' })}>
    <AppleMark />
    Download for Mac
  </a>
)

const Header = ({ lang }: Props) => {
  const [expanded, setExpanded] = useState(false)
  const links = (
    <>
      <a href="#features" onClick={() => setExpanded(false)}>
        Features
      </a>
      <a href="#platforms" onClick={() => setExpanded(false)}>
        Platforms
      </a>
      <Link to="/{-$lang}/docs/$" params={{ lang, _splat: 'ark/whats-new' }}>
        What’s new
      </Link>
      <Link to="/{-$lang}/docs/$" params={{ lang, _splat: 'ark' }}>
        Docs
      </Link>
    </>
  )

  return (
    <header className="ark-header">
      <a href="#top" aria-label="Ark home">
        <ArkWordmark />
      </a>
      <nav aria-label="Ark" className="ark-header__nav">
        {links}
      </nav>
      <div className="flex items-center gap-2">
        <a
          href={repository}
          className={buttonVariants({
            className: 'ark-header__github',
            variant: 'outline'
          })}>
          <GitHubMark /> GitHub <ArrowRightUp size={16} aria-hidden="true" />
        </a>
        <Popover isOpen={expanded} onOpenChange={setExpanded}>
          <Button variant="ghost" className="ark-header__menu">
            <HamburgerMenu aria-hidden="true" size={18} /> Menu
          </Button>
          <Popover.Content placement="bottom end">
            <Popover.Dialog aria-label="Ark navigation">
              <nav aria-label="Ark" className="grid min-w-44 gap-1 [&_a]:p-3">
                {links}
              </nav>
            </Popover.Dialog>
          </Popover.Content>
        </Popover>
      </div>
    </header>
  )
}

const features = [
  {
    title: 'Split View',
    image: 'pinned-split-view',
    alt: 'Two web pages open side by side in one Ark window',
    description: (
      <>
        Keep the map beside your itinerary. Open up to six pages together on Mac
        and pin the whole layout to your sidebar.
      </>
    )
  },
  {
    title: 'Spaces',
    image: 'space-profiles',
    alt: 'Ark Spaces with different colors and browser profiles',
    description: (
      <>
        Give work, personal projects, and weekend plans their own tabs and pins.
        Choose a different profile for each Space to keep sign-ins separate.
      </>
    )
  },
  {
    title: 'Glance',
    image: 'glance-link-preview',
    alt: 'A floating preview of Field Notes over another tab in Ark',
    description: (
      <>
        Shift-click a link to peek at the page without losing your place. Press{' '}
        <ShortcutKey shortcut="Esc" /> to close it or{' '}
        <ShortcutKey shortcut="⌘ O" /> to keep it as a tab.
      </>
    )
  }
]

const FeatureTour = () => (
  <section
    id="features"
    className="ark-tour"
    aria-labelledby="ark-tour-heading">
    <h2 id="ark-tour-heading">A closer look at Ark.</h2>
    <Tabs className="ark-tour__tabs" defaultSelectedKey={features[0].image}>
      <Tabs.ListContainer className="ark-tour__switcher">
        <Tabs.List aria-label="Mac features">
          {features.map(({ title, image }) => (
            <Tabs.Tab key={image} id={image}>
              {title}
              <Tabs.Indicator />
            </Tabs.Tab>
          ))}
        </Tabs.List>
      </Tabs.ListContainer>
      {features.map(({ description, image, alt }) => (
        <Tabs.Panel key={image} id={image} className="ark-tour__panel">
          <p>{description}</p>
          <div className="ark-tour__picture">
            <img
              src={`/preview/ark/mac/features/${image}.png`}
              loading="lazy"
              alt={alt}
            />
          </div>
        </Tabs.Panel>
      ))}
    </Tabs>
  </section>
)

const Platforms = ({ lang }: Props) => (
  <section
    id="platforms"
    className="ark-platforms"
    aria-labelledby="ark-platforms-heading">
    <div>
      <h2 id="ark-platforms-heading">Get Ark.</h2>
      <p>Mac beta · macOS 26 or later</p>
      <DownloadLink />
    </div>
    <Accordion
      aria-label="Platforms and migration"
      className="ark-platforms__questions">
      <Accordion.Item>
        <Accordion.Heading>
          <Accordion.Trigger>
            Can I bring my tabs from Arc?
            <Accordion.Indicator />
          </Accordion.Trigger>
        </Accordion.Heading>
        <Accordion.Panel>
          <Accordion.Body>
            Yes. On Mac, Ark can import your Spaces, pinned tabs, nested
            folders, and open tabs from Arc. You can also bring over saved
            splits of up to six pages.{' '}
            <Link
              to="/{-$lang}/docs/$"
              params={{ lang, _splat: 'ark/comparison' }}>
              Compare Arc and Ark
            </Link>
          </Accordion.Body>
        </Accordion.Panel>
      </Accordion.Item>
      <Accordion.Item>
        <Accordion.Heading>
          <Accordion.Trigger>
            How do I try Ark on iPhone or iPad?
            <Accordion.Indicator />
          </Accordion.Trigger>
        </Accordion.Heading>
        <Accordion.Panel>
          <Accordion.Body>
            You can build the native app for iOS and iPadOS 26 or later with
            Xcode. The download above is for Mac.{' '}
            <a href={`${repository}/tree/timeline/apps/ark#development`}>
              See the build instructions
            </a>
          </Accordion.Body>
        </Accordion.Panel>
      </Accordion.Item>
      <Accordion.Item>
        <Accordion.Heading>
          <Accordion.Trigger>
            Is there an Android version?
            <Accordion.Indicator />
          </Accordion.Trigger>
        </Accordion.Heading>
        <Accordion.Panel>
          <Accordion.Body>
            Ark for Android is in development. It uses Android System WebView
            and adapts to phones, tablets, and foldables.{' '}
            <Link to="/{-$lang}/docs/$" params={{ lang, _splat: 'ark' }}>
              Follow development
            </Link>
          </Accordion.Body>
        </Accordion.Panel>
      </Accordion.Item>
    </Accordion>
  </section>
)

export default ({ lang }: Props) => (
  <div id="top" className="ark-site light">
    <div className="ark-site__sky" />
    <Header lang={lang} />
    <main>
      <section className="ark-hero" aria-labelledby="ark-title">
        <h1 id="ark-title">
          A browser that feels like <em>home.</em>
        </h1>
        <p>
          <span className="sm:block">
            Meet Ark, a native browser for Mac, iPhone, and iPad.
          </span>{' '}
          Give every project its own Space and keep your favorite tabs close.
        </p>
        <div className="ark-hero__actions">
          <DownloadLink />
          <a
            href="#features"
            className={buttonVariants({
              className: 'ark-hero__tour',
              variant: 'outline',
              size: 'lg'
            })}>
            Take a tour <ArrowDown size={18} aria-hidden="true" />
          </a>
        </div>
        <a
          className="ark-hero__release"
          href={`${repository}/releases/tag/v${macVersion}`}>
          v{macVersion} beta <span>·</span> macOS 26 or later
        </a>
        <BrowserPreview />
      </section>
      <FeatureTour />
      <Platforms lang={lang} />
    </main>
    <footer className="ark-footer">
      <a href="#top" aria-label="Ark home">
        <ArkWordmark />
      </a>
      <a href="https://vezham.com">By Vezham</a>
      <a href={`${repository}/releases`}>Releases</a>
      <Link to="/{-$lang}/docs/$" params={{ lang, _splat: 'ark' }}>
        Docs
      </Link>
      <a href="#top">
        Back to top <ArrowUp size={16} aria-hidden="true" />
      </a>
    </footer>
  </div>
)
