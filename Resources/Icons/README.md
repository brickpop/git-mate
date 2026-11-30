# Icons

The source (SVG) is `source/AppIcon.svg`: the standard git branch icon (a line, a branch curving off, three hollow points), in white on a dark indigo gradient square (RGB 69,66,95 to 38,36,54). The file the app uses is `Resources/AppIcon.icns`, the app icon at 16–1024 px, named by `CFBundleIconFile = AppIcon` in Info.plist.

## Rebuilding

After you change `source/AppIcon.svg`, run from the repository root:

```sh
tools/make-icons.sh
```

It needs Node.js and npm (Linux or macOS). It renders the SVG with `@resvg/resvg-js` 2.6.2, installed into a temporary folder for the run with `npm ci` from the lockfile in `tools/icons/` (every package checked against its sha512), and writes `AppIcon.icns` into `Resources/`: the app icon at 16, 32, 64, 128, 256, 512 and 1024 px.

The output is the same byte for byte on every run, so `git diff` shows only real changes.
