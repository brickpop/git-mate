# Icons

The source (SVG) is `source/AppIcon.svg`: a branch that leaves main and joins it again, drawn as white outlines (lines and hollow points, one color) on a dark gradient square. The file the app uses is `Resources/AppIcon.icns`, the app icon at 16–1024 px, named by `CFBundleIconFile = AppIcon` in Info.plist.

## Rebuilding

After you change `source/AppIcon.svg`, run from the repository root:

```sh
tools/make-icons.sh
```

It needs Node.js and npm (Linux or macOS). It renders the SVG with `@resvg/resvg-js` 2.6.2, installed into a temporary folder for the run with `npm ci` from the lockfile in `tools/icons/` (every package checked against its sha512), and writes `AppIcon.icns` into `Resources/`: the app icon at 16, 32, 64, 128, 256, 512 and 1024 px.

The output is the same byte for byte on every run, so `git diff` shows only real changes.
