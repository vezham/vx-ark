import {
  AltArrowLeft,
  AltArrowRight,
  Calendar,
  Camera,
  Case,
  Compass,
  DownloadMinimalistic,
  Home,
  Letter,
  MapPoint,
  MusicNote2,
  Notebook,
  Refresh,
  Sidebar,
  Tuning2
} from '@vezham/icons-react'
import { Tabs } from '@vezham/react-v3'

import './browser-preview.css'
import { GitHubMark } from './marks'

const itinerary = [
  ['Reykjavík', 'Walk the harbor and visit the old town.'],
  ['Vík', 'Follow the black sand beaches along the south coast.'],
  ['Höfn', 'Watch the light change over the mountains.']
]

const TravelJournal = () => (
  <div className="ark-journal">
    <img
      src="/ark/iceland.webp"
      alt="Green cliffs above a black sand beach in Iceland"
      width={1586}
      height={992}
      fetchPriority="high"
    />
    <div className="ark-journal__masthead">
      <span className="inline-flex items-center gap-[0.45em]">
        <svg
          width="1.65em"
          viewBox="0 0 36 22"
          fill="none"
          stroke="currentColor"
          strokeWidth="2.4"
          aria-hidden="true">
          <path d="M2 20 13 3l11 17H2Zm16-9 5-8 11 17h-6" />
        </svg>
        Northbound
      </span>
      <span className="ark-journal__issue">
        Travel journal &nbsp; / &nbsp; Vol. 01
      </span>
    </div>
    <div className="ark-journal__cover">
      <span>A field guide to</span>
      Iceland
    </div>
    <span className="ark-journal__credit">63°25′ N &nbsp; 19°00′ W</span>
  </div>
)

export const BrowserPreview = () => (
  <Tabs
    aria-label="Ark on Mac"
    className="ark-window"
    defaultSelectedKey="iceland"
    orientation="vertical">
    <div className="ark-window__sidebar">
      <div aria-hidden="true">
        <div className="ark-window__toolbar">
          <span className="ark-window__lights" />
          <Sidebar />
          <AltArrowLeft />
          <AltArrowRight />
          <Refresh />
        </div>
        <div className="ark-window__address">
          <Compass />
          northbound.travel
        </div>
        <div className="ark-window__favorites">
          <span>
            <Letter color="#1677ed" weight="filled" />
          </span>
          <span>
            <GitHubMark />
          </span>
          <span>
            <MusicNote2 color="#ec4262" weight="filled" />
          </span>
          <span>
            <Calendar color="#ba502c" weight="duotone-filled" />
          </span>
        </div>
        <div className="ark-window__space">
          <Home weight="filled" /> Personal
        </div>
      </div>
      <Tabs.List aria-label="Ark preview" className="ark-window__tabs">
        <Tabs.Tab id="iceland">
          <Compass weight="filled" />
          Iceland
        </Tabs.Tab>
        <Tabs.Tab id="itinerary">
          <MapPoint color="#168566" weight="filled" />
          Itinerary
        </Tabs.Tab>
        <Tabs.Tab id="notes">
          <Notebook color="#b36d0c" weight="filled" />
          Field notes
        </Tabs.Tab>
      </Tabs.List>
      <div className="ark-window__dock" aria-hidden="true">
        <DownloadMinimalistic />
        <Home weight="filled" />
        <Case />
        <Tuning2 />
      </div>
    </div>
    <Tabs.Panel id="iceland" className="ark-window__panel">
      <TravelJournal />
    </Tabs.Panel>
    <Tabs.Panel id="itinerary" className="ark-window__panel">
      <div className="ark-notes">
        <MapPoint />
        <h3>South coast itinerary</h3>
        {itinerary.map(([place, description], index) => (
          <p key={place}>
            <strong>
              Day {index + 1} · {place}
            </strong>
            {description}
          </p>
        ))}
      </div>
    </Tabs.Panel>
    <Tabs.Panel id="notes" className="ark-window__panel">
      <div className="ark-notes">
        <Camera />
        <h3>Field notes</h3>
        <p>
          At the edge of Vík, the road falls away to black sand. A red roof
          catches the last of the light.
        </p>
        <img
          loading="lazy"
          width={1586}
          height={992}
          src="/ark/iceland.webp"
          alt="A small farmhouse on the Icelandic coast"
        />
      </div>
    </Tabs.Panel>
  </Tabs>
)
