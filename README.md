# Luma

A tiny menu bar app that controls the brightness of **every** connected display — the built-in
panel and external monitors — from one place.

- **One slider per display**, plus an "All displays" slider and a **Link** toggle to move them together.
- **Real hardware brightness** on external monitors via DDC/CI (no washed-out overlay), with
  automatic fallback to software (gamma) dimming for monitors or adapters that block DDC.
- **Brightness keys follow the pointer**: F1/F2 (or 🔅/🔆) change whichever display the mouse pointer
  is on, with an on-screen indicator. Luma asks for Accessibility access on first launch for this.
  `⌃⌥⌘↑` / `⌃⌥⌘↓` do the same and work without any permission.
- Remembers settings per physical monitor, restores colors on quit, launch at login.
- **Featherweight:** about 15 MB of memory and 0% CPU when idle. No timers or polling; it only wakes up when you
  move a slider, press a shortcut, or a display is connected.

Right-click a display in the menu to switch its control method (System / DDC/CI / Software).

## Install

```sh
brew install --cask dinopuguh/tap/luma
```

Requires an Apple Silicon Mac on macOS 13 Ventura or later.

Luma is signed with its own long-lived certificate but not notarized by Apple, so the cask clears the
quarantine flag to let it open normally. If you download the zip by hand instead, run
`xattr -dr com.apple.quarantine /Applications/Luma.app` once. Every release uses the same certificate,
so the Accessibility permission you grant once stays in place across updates.

## Security

No network access, no third-party dependencies, and release builds come with a signed provenance
attestation you can verify. See [SECURITY.md](SECURITY.md).

## How it works

| Display | Method |
| --- | --- |
| Built-in, Studio Display, Pro Display XDR | `DisplayServices` (same path as the system slider) |
| External monitor over USB-C / DisplayPort / HDMI | DDC/CI VCP `0x10` over the display's I2C bus (`IOAVService`) |
| Anything DDC can't reach (some docks, DisplayLink, Sidecar) | Gamma-table scaling (software dimming) |

Note: the built-in HDMI port on M1 / entry M2 Macs does not pass DDC; those monitors fall back to
software dimming.

## Build from source

Needs the Xcode command line tools (Swift 5.9+).

```sh
make run          # build dist/Luma.app and open it
make install      # copy to /Applications
make icon         # regenerate Resources/AppIcon.icns
```

## Release

Push a tag `vX.Y.Z`. The `Release` workflow builds `Luma-X.Y.Z.zip`, publishes a GitHub release and,
when the `TAP_GITHUB_TOKEN` secret is set, bumps `Casks/luma.rb` in
[`dinopuguh/homebrew-tap`](https://github.com/dinopuguh/homebrew-tap).

## License

MIT
