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

How long does it take to switch Spaces? Each number is the median of 12 switches on an Apple M1 Mac with 8 GB of memory, in milliseconds. The top and bottom layouts kept Bookmarks open. Hover timing starts once the bar is visible.

| Tab bar | 100k pins, docked | 100k pins, hover | 200k pins, docked | 200k pins, hover |
| --- | ---: | ---: | ---: | ---: |
| Left | 186 | 180 | 236 | 259 |
| Right | 183 | 178 | 261 | 233 |
| Top | 224 | 221 | 289 | 330 |
| Bottom | 224 | 224 | 298 | 290 |

Both tests used 20 Spaces, 10 profiles and 12 Favourites per profile. The smaller library had 10,000 folders and 1,000 open tabs. The larger one doubled those counts. Tabs loaded on demand.

These local tests used a signed Release build. Timings include Ark’s layout and display work and exclude website loading and monitor latency. [See detailed timings](apps/ark/tools/benchmark-layouts.csv) or [run the benchmark](apps/ark/tools/benchmark-layouts.md).

## Development

See the [Ark development guide](apps/ark/README.md) for build instructions and the shared Swift packages.

## License

[Business Source License 1.1](./LICENSE)
