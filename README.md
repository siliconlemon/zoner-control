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
- All bindings, deadzones and speeds live in `src/ZonerControl.ini` (installed copy: `%LOCALAPPDATA%\Programs\ZonerControl\ZonerControl.ini`).

## Controls

| Control | Action | With View held |
|---|---|---|
| A | Approved (green) | 5 stars |
| B | Select (red) | 2 stars |
| Y | Second (yellow) | 4 stars |
| X | To Do (purple) | 3 stars |
| R3 | Click the photo (zoom step, or fit when zoomed) | |
| L3 | Clear color tag | |
| Menu | Discard (Zamítnuto) | Pause / resume |
| LB / RB | Previous / next photo | RB: clear stars |
| D-pad | Move the selection in the list | Up / Down: restore / minimize Zoner |
| D-pad Left / Right | | Save the list / photo point (fallback) |
| View, tap | Second monitor + full screen, tap again to exit | |
| Share | Full preview (Shift+Enter), tap again to exit | |
| LT / RT | Zoom out / in | |
| Left stick | Scroll the list | |
| Right stick | Pan the photo | |

> [!NOTE]
> Discard (Zamítnuto) is a star rating in Zoner, not a color tag. Pressing Menu again doesn't remove it, clear the stars with View + RB.

## Install

1. Install [Zoner Studio](https://www.zoner.com/).
2. Download this repo and run `install.bat`.

The installer finds Zoner, uses an installed AutoHotkey v2 or downloads the portable one, and adds a **ZonerControl** shortcut to the Start menu. Right-click it to pin it to the taskbar. It can also install Microsoft GameInput, which is only needed for the Share button. `uninstall.bat` removes everything again.

## License

MIT License ([@siliconlemon](https://github.com/siliconlemon)), see [LICENSE](LICENSE) for full text.

Not affiliated with Zoner or Microsoft.

## Troubleshooting

If the left stick stops scrolling the photo list, or the triggers and the right stick stop acting on the photo (for example after a Zoner update), tell ZonerControl where the panes are by hand:

1. Put the mouse over the photo list. In the single monitor layout that is the filmstrip, in the second monitor layout the thumbnail grid. Hold **View** and press **D-pad Left**.
2. Put the mouse over the middle of the photo. Hold **View** and press **D-pad Right**.
3. If you use both layouts, repeat both steps in the other one. Each layout keeps its own spots.

The spots are saved under `[Points]` in `ZonerControl.ini` and are only used when the automatic detection can't find the panes. Set `UseCalibrated=1` to always use them, or delete the lines to forget them.
