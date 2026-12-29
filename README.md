<img src="icon.png" width="128" alt="Batch Resize icon">

# Batch Resize

A small native macOS app that resizes, converts and renames images in bulk, straight from Finder's right-click menu.

Select images in Finder, right-click, then choose **Quick Actions → Batch Resize…**. You can also open the app and drop images in.

## Features

- **Resize in pixels:** set a width, a height or both. Images keep their proportions unless you choose to stretch them, and small images aren't enlarged by default.
- **Convert** to JPG (with a quality setting), PNG or TIFF. Reads the image formats macOS supports, including HEIC and GIF.
- **Rename** with a live preview:
  - prefix / suffix
  - name + number
  - dimensions
  - date taken + number
  - lowercase with dashes
  - barcode only (`00000096385074- T1-100000003` becomes `96385074`)
  - regex find and replace, with groups such as `$1`
- **Originals are never changed.** Copies go to a `Resized` folder beside them, or a folder you choose, and existing files are never overwritten.
- **Keeps** rotation, RGB colour profiles, 16-bit depth (PNG and TIFF) and camera data. That includes GPS location, so check before sharing exported photos.

## Install

You need macOS 14 or later and Xcode 26 or later (it compiles the app and its icon).

```bash
git clone https://github.com/As1m0/batch-resize.git
cd batch-resize
./build.sh
```

This runs the tests, then installs the app to `/Applications` and the Quick Action to `~/Library/Services`. The app is signed for local use only, so build it on the Mac you want to use it on.

If the menu item is missing, choose **Quick Actions → Customise…** and tick it. If it shows an old icon, relaunch Finder.

## Uninstall

Delete `/Applications/Batch Resize.app` and `~/Library/Services/Batch Resize Images.workflow`.

## Good to know

- Images already in the chosen format and size are copied without re-compressing.
- Greyscale, CMYK and indexed images are converted to sRGB.
- Only the first page of a TIFF or frame of a GIF is exported.

## Code

| File | What it does |
|---|---|
| `Core.swift` | Sizing, naming and exporting |
| `App.swift` | The SwiftUI window |
| `AppIcon.icon` | The icon, editable in Icon Composer |
| `build.sh` | Tests, builds and installs (`./build.sh test` only runs the tests) |
| `test/main.swift` | The tests |

## License

[MIT](LICENSE)
