# Sketto

Capture and annotate screenshots, images, and PDFs on your Mac. Add arrows, labels, or numbered steps, then drag the result into another app.

![Sketto cutting out part of a quote, floating it, adding numbers and arrows, then dropping the image into a chat](Docs/Demo.gif)

## Install

Sketto requires Apple silicon and macOS 14 or later.

1. Download Sketto from [hiroki23.github.io/Sketto](https://hiroki23.github.io/Sketto/), or take `Sketto.dmg` from the [latest release](https://github.com/hiroki23/Sketto/releases/latest).
2. Open the disk image and drag **Sketto** to **Applications**. Eject the disk image.
3. Open Sketto from Applications and follow **Set Up Sketto** to allow screen recording.

The download is signed with Sketto’s own certificate and has no Apple notarization. macOS may block the first launch. Check the source and compare the file’s SHA-256 with the release checksum. If you trust the download, see [Apple’s instructions for opening apps safely](https://support.apple.com/en-us/102445). On managed Macs, local policy may prevent installation.

### Update

Choose **Sketto → Check for Updates…**. Sketto downloads the new version, checks that it comes from the same developer, and replaces itself when you restart it. Setup offers to tell you about new versions. It is checked at first, and nothing is looked up until you close setup with it checked. Sketto then asks GitHub for the latest version once a day, and shows a dot in the menu bar and a button in the editor when there is one. It downloads nothing until you choose **Update**. Change this anytime in **Settings**.

Versions up to 0.2.1 can’t update themselves. Install the next version from the disk image once, then allow screen recording again. In System Settings, remove the old Sketto entry if the switch has no effect. If Sketto can’t be set to open at login, select it in **General → Login Items & Extensions**, click **–** and try again.

### Move from Homebrew

Sketto is no longer on Homebrew. Quit Sketto and uninstall whichever you used before installing from the disk image. Your settings and documents stay in place. `--force` also removes older versions that Homebrew kept.

```sh
brew uninstall --formula --force sketto
```

```sh
brew uninstall --cask sketto-app
```

If `/Applications/Sketto.app` is a link you made for the formula, move it to the Trash. The `sketto` command goes away too. Use `open -a Sketto file.png` to open a file from Terminal.

## Try it

Open Sketto from Finder, Spotlight, or a launcher to bring the editor to the front. If no editor is open, Sketto opens a new canvas. You can also click the viewfinder in the menu bar and choose **Show Sketto**.

Choose **Help → Open Sample Document**. Drag a numbered step, move an arrow, or double-click the heading to edit it. The sample opens as a new document and requires no screen recording permission.

Sketto uses the first supported language in your macOS language preferences. English and Japanese are available. English is the fallback. To choose a language for Sketto alone, use **System Settings → General → Language & Region → Applications**.

## Capture and import

While Sketto is running, the following shortcuts work from other apps.

| Shortcut | Action |
| --- | --- |
| `⌃⌥W` | Capture the window under the pointer, including a floating image from another app. |
| `⌃⌥V` | Open a copied image or PDF. This preserves the resolution provided by the source app. |
| `⌃⌥S` | Drag to capture an area. Press Space to switch to window selection or Esc to cancel. |

Window capture includes visible window controls. To capture just the image, copy it or select an area.

- Use **Sketto → Settings** (`⌘,`) to change or disable shortcuts. You can also assign keys for the entire screen or the last selection. Red shortcuts are already in use.
- The Capture dropdown and menu bar icon offer timed capture, menu capture, and camera input. Choosing **Capture Window Under Pointer** from a menu gives you two seconds to move the pointer.
- Open files with `⌘O`, drag them onto the canvas, or use **Open With** in Finder. Apps that support macOS Services can send a selection to **Services → Edit in Sketto**.
- Closing or pinning the last editor window removes Sketto from the Dock. The menu bar icon, floating images and shortcuts stay available. Choose **Quit Sketto** in the menu bar or press `⌘Q` in the editor to quit the whole app.
- In **Settings → Startup and Dock**, enable **Open in the menu bar at login** to start without opening an editor when you sign in. If macOS asks for approval, allow Sketto in System Settings. Turn off **Show in Dock only while editing** to keep the Dock icon visible. Use **Pin Settings…** to configure floating images.

## Pin an image

Choose **Capture → Capture and Pin** to keep a screenshot in view while you work. Drag across any part of the screen, including the Dock. Press Space to pick a window or Esc to cancel. Sketto hides your pins during selection and restores them afterward. To pin the current editor page, click the pin beside Copy Image or press `⌥⌘P`.

Global pin shortcuts are off by default. Enable **Settings → Use pin shortcuts** to capture and pin with `⇧⌘2`, pin a copied image with `⌃⌥P`, or assign a key to show and hide all pins. Turning this option off releases those keys and remembers your assignments. The Capture menu and regular screenshot shortcuts remain available.

By default, Capture and Pin uses the macOS screenshot selector. Holding Control when you finish sends the screenshot to the clipboard. If you enable **Include the pointer in screenshots**, Sketto uses its own selector to capture the pointer.

- Press the capture shortcut once to show the image on all Spaces. Press it again before finishing the selection to limit the image to the current Space. A custom **Capture and Pin** shortcut follows the physical key when switching keyboard layouts.
- Drag to move, pinch to zoom, or scroll over the image to adjust opacity. Dragging temporarily reduces opacity. Right-click for more options, including **Save PNG**, position locking and display across Spaces.
- Right after **Capture and Pin**, press `⌘W` or Esc to close the image without clicking it. Esc continues through the most recent visible pins on this Space, skipping pins with **Click Through** enabled.
- With **Use pin shortcuts** on, point at a pin and press `⌘W` to close just that image, even while typing in another app. Hovering keeps keyboard focus where it is. Away from pins, `⌘W` goes to the focused window as usual.
- Use `⌘C` to copy the focused pin or `⌘S` to save it as a PNG. Both include annotations at full resolution, regardless of the pin’s size or opacity.
- Double-click to close. To edit, hover and click the pencil, or press Return while the pin has focus. Pin it again to return to its previous position. Sketto keeps the document and undo history while you switch views.
- **Click Through** lets you interact with the app underneath. Choose **Capture → Turn Off Click Through for All Pins** to regain control. The Capture menu also lets you show or hide all pins. You can assign a shortcut for this in Settings.

Pins are temporary. Closing an unedited capture or quitting Sketto removes it. Save an editable document from the editor to keep annotations for later.

## Annotate

Click a tool on the left or press its letter while the canvas has focus. The Tools menu also accepts `⌥⌘` plus the letter. A small triangle opens more options. Pin a tool palette to keep it open while drawing.

| Keys | Tools | How to use them |
| --- | --- | --- |
| `A` `L` | Arrow, line | Choose a single or double arrow or a straight line. Drag toward the tip. Hold ⌥ to reverse or ⇧ to snap to 45° increments. |
| `T` | Text | Click to type, Return for a new line, ⌘Return to finish, Esc to cancel. |
| `R` `U` `O` | Rectangle, rounded rectangle, ellipse | Hold ⇧ to constrain proportions or angles. Use the top handle to rotate. |
| `M` `I` | Pen, highlighter | Drag to draw. Hold ⇧ for a straight line. |
| `S` `N` | Stamp, numbered stamp | Click to place a stamp, drag for a leader, or double-click to add a label. Numbering restarts on each page. |
| `X` `B` | Pixelate, black out | Drag over an area. Tool size controls pixelation. |
| `K` | Crop and resize | Drag a selection and press Return to crop. Use the top controls to resize. |
| `V` | Select | Drag to select multiple annotations. Shift-click to add or remove an item. |

- Click an existing annotation to move it. Hold ⌘ while dragging to draw over it.
- The two buttons at the bottom left set the color and size for new annotations. One size level carries across tools. Each tool maps that level to its own scale, so you can switch from a fine pen to a broader highlighter. Press ⌥⌘1 through ⌥⌘5 to choose a level.
- Select an annotation and click the ellipsis near its lower-right corner, or right-click or Control-click the annotation. Use the menu to change its type, size, or color, duplicate it, or delete it. These edits leave your drawing defaults unchanged.
- Use the **Aa** samples in the text palette to compare outlined and plain text in your selected color. Open the color palette and click the ellipsis for more colors and style options.
- Nudge a selection with the arrow keys. Use `⌘D` to duplicate, Delete to remove, `⌘Z` to undo, and `⇧⌘Z` to redo.
- Press `⌘0` to fit the window or `⌘1` for actual size. Pinch to zoom, hold Space to pan, or drag the triangles outside the canvas to add margins.
- Use the Image menu to rotate or flip the page.

## Save and share

| Action | Result |
| --- | --- |
| `⇧⌘C` or the Copy Image button | Copy the current page with its annotations. |
| `⌘C` and `⌘V` | Reuse selected annotations in Sketto. Other apps receive the rendered page. |
| Drag the bottom tab | Send a file to Finder or an attachment field in the selected format. |
| `⌘E` | Export PNG, JPG, TIFF, GIF, BMP, HEIC, PDF, or PDF with Summary. Availability depends on your Mac. |
| `⌘S` or `⇧⌘S` | Save an editable `.skt` document or save a copy. |

**For sensitive content, black out the area, export a flattened image, and inspect it before sharing.** Pixelation can leave visual clues. Editable `.skt` files can retain hidden content and the entire source PDF.

For multipage PDFs, navigate between pages, filter annotated pages, or delete pages. Image exports include the current page. PDF exports can include all pages or only annotated pages. Annotated pages are flattened. The optional summary counts annotations by page and type.

## Use from scripts and AI agents

The app includes commands that draw annotations and read documents without opening a window. They don’t capture the screen and need no permission.

```sh
/Applications/Sketto.app/Contents/MacOS/Sketto render screenshot.png --marks marks.json -o annotated.png
```

```json
{"version": 1, "marks": [
  {"type": "step", "at": [120, 80], "text": "Open Settings"},
  {"type": "arrow", "from": [300, 200], "to": [420, 260]},
  {"type": "blackout", "rect": [40, 300, 220, 32]}
]}
```

- Coordinates are pixels from the upper-left corner. Run `inspect <file>` for page sizes and existing annotations as JSON.
- Save as `.skt` to let someone adjust the result in Sketto. Because `.skt` keeps hidden pixels, blackout and pixelate need `--allow-recoverable` there.
- Existing files are only replaced with `--force`. Errors name the field to fix. The exit status is 0 for success, 1 for a file problem and 2 for invalid input.
- Run `help` for every annotation type and option.

## Privacy and limits

- Sketto works locally without an account or cloud sync. It contacts GitHub only when you check for updates or have it tell you about new versions, which you choose during setup. Screen capture and camera use require permission. You can open files or paste images without granting either.
- Clipboard import happens on request. Services use a separate pasteboard. Temporary files for dragging and sharing are normally removed after 30 minutes or when Sketto quits.
- Images are limited to 32,768 pixels per side and 80 million pixels in total. Sketto reads the first frame of animated images. Password-protected PDFs are unsupported.

## Build and test

Sketto uses Swift Package Manager and macOS frameworks including AppKit, Core Graphics, ScreenCaptureKit, and AVFoundation. There are no third-party dependencies.

```sh
make app
open build/Sketto.app
```

Local builds use ad hoc signing by default. Use `make app CONFIG=debug` for a debug build.

macOS ties screen recording permission to the signature. Run `make preview-identity` once to create a self-signed certificate in your login keychain, so Preview keeps its permission between builds.

| Command | Purpose |
| --- | --- |
| `make try-app` | Open the editable sample in Sketto Preview (Sample). It has its own name and preferences, and leaves login items, global shortcuts, Services, and file associations alone. Quit the preview before rebuilding. |
| `make try-app PREVIEW_PIN_SHORTCUTS=1` | Open the resident preview with a blank editor, overlapping squares in the menu bar and a blue Dock icon with a yellow P badge. Enable **Use pin shortcuts** in Preview settings to try global pin shortcuts. The installed app keeps its regular shortcuts. To try login and launcher behavior, build in a stable location with `PREVIEW_APP="$HOME/Applications/SkettoPreview.app"`. Turn off login in Preview settings before removing it. |
| `make try-update` | Open the resident preview with a newer local build waiting, then choose **Check for Updates…** to try a real update. Requires the preview certificate. |
| `make release-dmg` | Build the signed disk image, update archive and `SHA256SUMS` for a release. Requires the release certificate. |
| `make dmg` | Build and verify a disk image with a link to Applications. |
| `make test` | Run drawing, interaction, file, shortcut, and localization tests. |
| `make test-window` | Capture only the test process’s own window in a graphical session on macOS 14.4 or later. |
| `make preview` | Generate the editable sample, editor screenshot, and two animations in `.claude/tmp/preview/` using the editor’s own controls. `Story.gif` is the README demo, and `Demo.gif` shows drawing alone. |
| `make check` | Run the tests, build the app, and verify its signature. |

In either preview, choose **Capture → Pin Sample Image** to try the pin shortcuts with a bundled image. This works without screen recording permission.

The download page is in [Site](Site), in English and Japanese, with no build step. Open it with any local web server. Running the **Publish site** workflow puts it online, after checking that the latest release has the disk image it links to.

## Add a language

Copy [en.lproj](Sources/Sketto/Resources/en.lproj) to a sibling folder named for the locale, such as `fr.lproj`. Translate the values in `Localizable.strings`, `InfoPlist.strings`, and `ServicesMenu.strings`. Keep keys and format arguments intact. Use positional arguments such as `%2$@` if the word order changes.

Run `make preview PREVIEW_LANGUAGE=fr` and copy the generated `Shortcuts.skt` into the new folder. Run `make check` to compare translations and check the app bundle. The build discovers language folders automatically. The English README demo uses `make preview PREVIEW_LANGUAGE=en`.

## License

[MIT](LICENSE)
