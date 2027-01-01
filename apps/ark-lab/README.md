# Ark Lab

Ark Lab is the macOS app for testing Ark’s interface with sample data. Its `ArkLab` target
compiles Ark’s Mac UI and shared views with the `ARK_LAB` flag. Only the Debug lab target links `VxLab`. The local `arklab` command
can drive the window, run agent scenarios and capture screenshots or recordings.

## Running alongside Ark

|                  | Ark              | Ark Lab                                     |
| ---------------- | ---------------- | ------------------------------------------- |
| Bundle ID        | `app.vezham.ark` | `app.vezham.ark.lab`                        |
| Data             | its own app data | separate defaults, history and website data |
| Agent (MCP) port | 47913            | 47914 (`ArkAgentPort` in Info.plist)        |
| Default browser  | can be picked    | never registers for http/https              |

Both apps can run at once. Debug builds of Ark use `app.vezham.ark.dev`. Ark Lab registers
with MCP as `ark-lab` and has automatic updates disabled.

## Package boundary

`VxLab` provides the control listener, input, window inspection and screenshot and recording tools. Ark Lab supplies the browser data, mock websites, agent scenarios and app-specific commands. Keep `VxLab` and `ARK_LAB` confined to this Debug project. The Ark project has no dependency on the Lab product.

## Mocks

- **Radar** lists four development servers. Ports 47940, 47941 and 47943 serve a Northwind
  shop, a worktree version of the shop and a component gallery on localhost. Port 47942
  represents a stopped server.
- **Notes** starts with five open, answered or resolved notes on the shop pages. Resetting
  Ark Lab restores those examples.
- **Agents** runs scripted sessions through Ark’s real MCP tools. The `history` scenario runs
  at launch. Use `fix-notes` to exercise a review or `blocked` to see a refused call.

## Driving it

From the workspace root, run `pnpm nx run ark-lab:build-mac`. This generates
`apps/ark-lab/ArkLab.xcodeproj` and builds `dist/ark-lab/Build/Products/Debug/Ark Lab.app`.
To build and run from `apps/ark-lab/` instead, use the CLI.

```bash
tools/arklab build
tools/arklab launch          # opens in the background, without taking focus
tools/arklab shot out.png    # the window only, even while covered; 2x on Retina
tools/arklab click 448 226   # window points from the top-left (screenshot pixels / 2)
tools/arklab type "Grace Hopper"
tools/arklab key k cmd       # ⌘K
tools/arklab key return
tools/arklab do panel '{"tool":"radar"}'
tools/arklab agent fix-notes 0.8
tools/arklab record 5 out.mov
tools/arklab state           # spaces, tabs, panel, notes, agents, as JSON
tools/arklab reset           # back to fresh mock data
```

Run `tools/arklab` with no arguments for the full list. The control server listens on
`http://127.0.0.1:47930`. Use `GET /` to list the routes. Set `ARK_LAB_PORT` for the CLI
if the build uses a different `ArkLabControlPort`. To show onboarding, set
`ARK_LAB_WELCOME=1` in the Xcode scheme. `ARK_LAB_RESET=1` clears Lab data at launch.

The CLI posts input to the app’s event queue without moving the pointer or requiring
Accessibility permission. The window can stay in the background. Screenshots and
recordings use the terminal's Screen Recording permission (`screencapture -l` and
the `vx-lab-record` SwiftPM executable from the same shared package checkout).

### Limits

- `tree`, `find` and `press` see AppKit views such as the split view, web view and window
  buttons. SwiftUI only builds its accessibility tree for a real assistive client.
  Find SwiftUI controls by screenshot and click by coordinates.
- Clicks that open a native menu run inside that menu's tracking loop. Pick items with `key`
  (arrows and return) or `key escape` to close it.
- `do` accepts the actions `newTab`, `selectSpace`,
  `selectTab`, `panel`, `toggleSidebar`, `toast`, `appearance` (light, dark, system), `resize`,
  `front`, `pauseAgents`, `clearActivity`.
