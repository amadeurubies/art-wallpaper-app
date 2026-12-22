# Contributing

The app is written in Swift with SwiftUI and AppKit, and has no third-party dependencies. It builds with Apple's Command Line Tools alone.

## Where things are

| Path | What it holds |
|---|---|
| `Sources/WallpaperCore` | Everything that can be tested without a screen: the catalogue, preferences, ratings, rotation, layout, label and drawing |
| `Sources/ArtWallpaper` | The menu bar item, the window and its pages. `AppModel.swift` holds the state and the timer |
| `Resources/catalogue.json` | The collections, then one painting per line |
| `Resources/Thumbs` | A thumbnail of each painting, up to 480 pixels on its longer side, named after its id |
| `tools/catalogue.py` | Checks licences and image links, and prepares new paintings |
| `tools/icon.swift` | Draws `Resources/AppIcon.icns` |
| `scripts/build-app.sh` | Builds the app and a zip into `dist/` |

## Run it without changing your desktop

```sh
swift build
ART_WALLPAPER_DRY_RUN=1 ART_WALLPAPER_HOME=/tmp/art-wallpaper .build/debug/ArtWallpaper
```

- `ART_WALLPAPER_DRY_RUN=1` does everything except set the wallpaper. It prints the file it would have used.
- `ART_WALLPAPER_HOME` keeps settings, ratings and downloads in another folder.
- `ART_WALLPAPER_SNAPSHOTS=<folder>` draws every page to a PNG, light and dark, then quits.

To pass these to the built app, use `open -n --env NAME=value "dist/Art Wallpaper.app"`. Running the program inside the bundle directly may quit at once.

## Check a change

```sh
swift test
```

`WallpaperCoreTests` covers when changes fall (including clock changes), how often favourites appear, whether labels can be read, and the catalogue's rules. `ArtWallpaperTests` covers the app's own state: starting, pausing, going back, removing pictures, downloading, and what happens when two of these overlap. It uses a stand-in for the museums' servers and a pretend desktop, so it never goes online or changes your wallpaper. Nothing tests the last step, handing the finished file to macOS, so check that by eye.

Two things to know before you edit:

- Views use `@Local` instead of `@State`, because the `@State` macro needs Xcode.
- `Package.swift` doesn't declare `Resources`, because SwiftPM would write the path of your home folder into the app. `build-app.sh` copies the folder instead.

## Add a painting

1. Check the rules: the artist died in 1955 or earlier (or is unknown and worked before 1850), the work was made before 1931, and its image is marked public domain or CC0 on Wikimedia Commons or one of the museum sites that `tools/catalogue.py` knows. Leave a work out if its owner or the artist's estate claims copyright in it, or if its date is only a guess that runs past 1930.
2. Add a line to `works` in `Resources/catalogue.json`. Leave out `aspect` and `focus`.

   ```json
   {"id": "artist-title", "title": "…", "originalTitle": "…", "artist": "…", "life": "Dutch, 1853–1890", "date": "1889", "medium": "oil on canvas", "museum": "…", "collections": ["famous", "night"], "times": ["night"], "image": "https://…", "source": "https://commons.wikimedia.org/wiki/File:…", "licence": "Public domain"}
   ```

   `times` lists the times of day the picture suits (`dawn`, `day`, `dusk`, `night`), or is empty for any. Two optional fields: `trim` cuts off a border, as fractions of each edge (`{"t": 0.02, "r": 0, "b": 0.02, "l": 0}`), and `"neverCrop": true` always shows the whole picture. On Commons, use an image at least 3,000 pixels wide if there is one.
3. Run these. The first downloads the image, makes its thumbnail and finds its focal point.

   ```sh
   python3 tools/catalogue.py prepare
   python3 tools/catalogue.py licences
   swift test
   ```
4. Look at the thumbnail. If a crop would cut off the subject, set `focus` by hand: `[across, down]`, from 0 to 1, starting at the top left.
