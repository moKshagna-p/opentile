# OpenTile

A native tiling window manager for macOS, built around trackpad gestures.

Built on [AeroSpace](https://github.com/nikitabobko/AeroSpace), OpenTile combines window tiling, gesture previews, and workspace shortcuts in a menu bar app. The tiling engine is included.

[Download](https://github.com/moKshagna-p/opentile/releases) · [Contributing](CONTRIBUTING.md) · [Report an issue](https://github.com/moKshagna-p/opentile/issues)

## Installation

Requires **Apple Silicon, macOS 14 or later**, and a built-in trackpad for gesture controls.

1. Download and extract the app ZIP from [Releases](https://github.com/moKshagna-p/opentile/releases).
2. Move **OpenTile.app** to **Applications** and quit standalone AeroSpace.
3. Open OpenTile, complete **Permission Setup**, and select **Enable Gestures**.

**Accessibility** is required to control windows. **Screen Recording** is optional and enables workspace animations using snapshots kept in memory. Workspace switching works without it.

Apple Development builds are not notarized. Updates or signing changes may require renewed permissions; see [release signing](RELEASING.md).

## Controls

Start with a focused tiled window. Movement previews show where a window will be placed before release.

| Action | Gesture |
| --- | --- |
| Move or swap | Pinch inward with two fingers, hold briefly, then move together. Release over a tile's center to swap or near its edge to insert. |
| Resize | Hold Option before touching the trackpad. Pinch inward to grow or spread outward to shrink; lift to apply. |
| Switch workspace | Hold Control–Option, draw a saved symbol with one finger, then release the keys. |
| Open an app | Hold Option, draw a saved app symbol with one finger, then release Option. |
| Cancel | Press Escape before applying a gesture. |

Teach symbols from **Draw to Switch Workspace** or **Draw to Open App** in the menu. Each symbol requires three examples. Workspace controls remain available while gestures are paused.

Workspace transitions skip their snapshot animation when capture or switching is slow, so optional effects do not keep adding delay under load.

Tile sizes ease into place together when you resize with a gesture or shortcut, or when OpenTile reflows a layout. This also applies to Scrolling Tiling. Dragging a window edge follows the pointer directly. Reduce Motion skips the animation.

### Scrolling tiling

On one active display, new tiled windows join a horizontal strip in every workspace by default. Hold **Control–Command** and swipe left or right with two fingers. The strip follows the swipe, then settles on a column and focuses its window. Clicking a neighboring window also brings its column into view. OpenTile leaves each app’s title bar and controls in place.

Use **Option–H** and **Option–L** to focus and slide to neighboring columns with the default Vim-style bindings. **Option–J** and **Option–K** move between vertically stacked windows. To toggle the mode from the keyboard, add this binding under `[mode.main.binding]` in your window manager configuration and reload it.

```toml
alt-shift-slash = 'exec-and-forget open -g -b com.mokshagna.opentile opentile://scrolling-tiling'
```

Resize the focused tile with **Option–Minus** to shrink it or **Option–Plus** or **Option–Equals** to grow it. In a custom config, bind `alt-minus` to `resize smart -50` and `alt-shift-equal` and `alt-equal` to `resize smart +50`.

Use **Scrolling Tiling** in the OpenTile menu to turn it off for the current workspace until restart. Turning it off restores the previous root layout. Reduce Motion keeps direct scrolling and skips the animated settle. Scrolling works without Screen Recording permission.

Trackpad support is experimental and uses Apple's private `MultitouchSupport` framework. Native macOS gestures may also respond.

## Desktop options

- **Split menu bar:** workspace buttons, app icons, system controls, and a Pomodoro timer with adjustable focus and break lengths. Set the active workspace colour with `defaults write com.mokshagna.opentile barAccentColor '#RRGGBB'`. Set the native menu bar to auto-hide in macOS settings before enabling it. When you reveal the native menu bar at the top edge, OpenTile hides its own bar on that display until the native bar closes.
- **Wallpapers:** press **Control–Option–W** to browse `~/Pictures/Wallpapers`. Visible thumbnails take priority while browsing. Images apply to all connected displays; videos are converted to stills.
- **Integrations:** optional [CodexBar](https://github.com/steipete/CodexBar) usage meters, led by the provider you are using, and Apple Music playback controls. Music requires Automation permission; artwork lookup may send track metadata to Apple's catalog.

**Phone Pad** is an experimental mobile companion in [PhonePad/](PhonePad/), available through development builds. It requires a separate mobile app and an HTTPS/WebSocket tunnel. Keep pairing QR codes private. Android has been tested on a physical device; iPhone flows and a dedicated security audit remain outstanding.

## Configuration

OpenTile reads `~/.opentile.toml` or `${XDG_CONFIG_HOME:-~/.config}/opentile/opentile.toml`, then falls back to an existing AeroSpace configuration. Open or reload configuration from the menu.

In-app updates are provided by Sparkle, with manual and automatic checks available from the menu.

## Development

Requires **Swift 6.2 or later** and compatible Command Line Tools. Full Xcode is not required for the Mac app.

```sh
scripts/test.sh
OPENTILE_SIGNING_IDENTITY="-" scripts/package.sh
```

Run from the repository root. Packaging writes an ad hoc signed app, ZIP, and checksum to `.build/package/`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for development and testing, and [RELEASING.md](RELEASING.md) for signing and distribution.

## Acknowledgments

Built with [AeroSpace](https://github.com/nikitabobko/AeroSpace) and [Sparkle](https://sparkle-project.org/), with interface inspiration from [Omarchy](https://github.com/omacom/omarchy). Bundled dependency licenses ship with the app.
