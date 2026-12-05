<p style="text-align:left">
  <img src="assets/icon.svg" width="180" alt="ZonerControl logo" />
</p>

# ZonerControl

Cull photos in Zoner Studio X with an Xbox controller. An AutoHotkey v2 script that puts color tags, stars, discard, zoom, pan and navigation on the controller, and works in both the single and the second monitor layout.

## Features

- Color tags on the face buttons, matched to the button colors.
- Works in Zoner's second monitor mode no matter which window was clicked last. Keys and mouse actions are sent to the right pane automatically.
- Left stick scrolls the photo list without changing the selection, right stick pans the zoomed photo, triggers zoom.
- Only active while Zoner is in front. Everywhere else the controller behaves normally.
- Starts Zoner, exits when Zoner closes, survives the controller disconnecting.
- All bindings, deadzones and speeds live in `ZonerControl.ini`.

## Controls

| Control | Action | With View held |
|---|---|---|
| A | Approved (green) | 5 stars |
| B | Select (red) | 2 stars |
| Y | Second (yellow) | 4 stars |
| X | To Do (purple) | 3 stars |
| R3 | Clear stars | Clear stars |
| L3 | Clear color tag | |
| Menu | Discard | Pause / resume |
| LB / RB | Previous / next photo | |
| D-pad | Move the selection in the list | Up / Down: restore / minimize Zoner |
| D-pad Left / Right | | Save the list / photo point (fallback) |
| View, tap | Second monitor + full screen, tap again to exit | |
| LT / RT | Zoom out / in | |
| Left stick | Scroll the list | |
| Right stick | Pan the photo | |

## Install

1. Install [Zoner Studio](https://www.zoner.com/).
2. Download this repo and run `install.bat`.

The installer finds Zoner, uses an installed AutoHotkey v2 or downloads the portable one, and adds a **ZonerControl** shortcut to the Start menu. Right-click it to pin it to the taskbar. `uninstall.bat` removes everything again.

## Pricing

This project is open-source and free, forever.

## Contributions

Open to issues and pull requests. If you've got a cool idea, improvement suggestion, or a weird edge case, let me know.

## License

MIT License ([@siliconlemon](https://github.com/siliconlemon)), see [LICENSE](LICENSE) for full text.

Not affiliated with Zoner or Microsoft.
