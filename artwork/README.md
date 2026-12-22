# App artwork

Edit the SVG named after the app in Inkscape or another vector editor. The window clips the view behind it, so you can move the sun or change the hills without redrawing the frame.

Run this from the project root with [uv](https://docs.astral.sh/uv/) installed.

```sh
uv run tools/artwork.py
```

The exporter writes 3 PNGs per app to `apps/<app>/addon/resources/`: a 512 × 512 icon & 1920 × 1080 fanart for Kodi, and the transparent 168 × 168 startup mark Kodi & Flutter share. Commit them with the SVG; the build uses them directly.

## Add a window

Copy [oriel.svg](oriel.svg) & name it after the new app's folder. The exporter finds apps by `apps/*/addon/addon.xml`.

Keep the 200 × 200 canvas transparent. Draw a distinct silhouette about 170 units across its longest side, with 10 units between panes. The gaps should still separate the panes at 64 pixels.

Change the title, the `window` clipping path & the colours of the sky and foreground. The `color` attribute on the opening `<svg>` tag tints the light behind the window. [icon.svg](icon.svg) & [fanart.svg](fanart.svg) show Oriel; the exporter swaps in each app's window & tint.
