<p align="center">
  <a href="https://vezham.com" target="_blank" rel="noreferrer">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://static.cdn.vezham.com/images/logo-white.png">
        <img src="https://static.cdn.vezham.com/images/logo-black.png" width="20%" alt="vezham">
      </picture>
      <h3 align="center">Vezham</h3>
  </a>
</p>
<hr>

# Vezham Ark

Ark is a browser for Mac, iPhone and iPad. Group tabs into Spaces, keep work and personal accounts in separate profiles, and compare pages side by side in Split View.

## Watch the 44-second tour

<a href="apps/ark/Mac/Resources/ark-film.mp4?raw=true">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="preview/ark/mac/onboarding-dark.jpg">
    <img src="preview/ark/mac/onboarding.jpg" width="100%" alt="Watch the Ark onboarding video, starting with a tour of Spaces">
  </picture>
</a>

[Play the onboarding video](apps/ark/Mac/Resources/ark-film.mp4?raw=true) · [Watch in dark mode](apps/ark/Mac/Resources/ark-film-dark.mp4?raw=true)

## Mac performance

Ark 1.1.76 met its Space switching targets in **11 of 11 large-library tests** on an Apple M2 Mac mini with 8 GB of memory and macOS 26.7.4. We selected these cases for a rerun because their medians exceeded the targets on GitHub’s virtual M1 runner.

|    Pins | Open tabs | Cases | Median per case | Median target | Slowest switch |
| ------: | --------: | ----: | --------------: | ------------: | -------------: |
| 100,000 |     1,000 |     7 |      172–214 ms |        250 ms |         259 ms |
| 200,000 |     2,000 |     4 |      213–272 ms |        400 ms |         325 ms |

Each case measured 12 switches in a synthetic library with 20 Spaces and 10 profiles. The rerun covered all four tab bar positions, with Bookmarks open for Top and Bottom. Hover timing began after the bar appeared. Timings include layout and display work and exclude page loading and monitor latency.

At 100,000 pins, four of 84 individual switches took longer than 250 ms. Each was the first switch across profiles in a Top or Bottom case and took 255–259 ms.

[Results by layout](apps/ark/ArkBenchmarks/mini-m2-1.1.76/timings.csv) · [All 132 switches](apps/ark/ArkBenchmarks/mini-m2-1.1.76/switches.csv) · [Run ArkBenchmarks](apps/ark/tools/benchmark-layouts.md)

<details>
<summary>Earlier results for all layouts and BrowserBench (Ark 1.1.75)</summary>

On the same Mac mini, switching Spaces took **100–107 ms** and switching tabs took **40–46 ms** with 800 pins and 200 open tabs. These ranges cover the medians for all four layouts, docked and hover-revealed.

The larger tests used 100,000 and 200,000 pins. Each cell shows the median of 12 Space switches in milliseconds. Top and bottom kept Bookmarks open. Hover timing starts once the bar is visible.

| Tab bar | 100k pins, docked | 100k pins, hover | 200k pins, docked | 200k pins, hover |
| ------- | ----------------: | ---------------: | ----------------: | ---------------: |
| Left    |               177 |              178 |               226 |              228 |
| Right   |               176 |              178 |               221 |              228 |
| Top     |               216 |              218 |               282 |              284 |
| Bottom  |               218 |              217 |               282 |              288 |

Both libraries used 20 Spaces, 10 profiles and 12 Favourites per profile. The first had 10,000 folders and 1,000 open tabs. The second doubled those counts. Tabs loaded on demand. After visiting 100 local pages in the larger library, a tour of all 20 Spaces took a median **326 ms per switch** with the bottom bar revealed and Bookmarks open.

The tests used a signed Ark 1.1.75 benchmark build on macOS 26.7.4. Timings cover app layout and display work, excluding website loading and monitor latency. The 200k bottom-hover result comes from a rerun after the window lost focus.

One run of each [BrowserBench](https://browserbench.org/) suite on the same Mac scored **36.6** in Speedometer 3.1, **296.69** in JetStream 3.0 and **7,919.82** in MotionMark 1.3.2 at 60 Hz. Scores vary with hardware, viewport and background activity.

[Full M2 results](apps/ark/ArkBenchmarks/mini-m2.csv) · [Earlier M1 results](apps/ark/tools/benchmark-layouts.csv)

</details>

## Development

See the [Ark development guide](apps/ark/README.md) for build instructions and the shared Swift packages.

## License

[Business Source License 1.1](./LICENSE)
