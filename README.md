# Glint

A tiny screenshot app for the Mac menu bar.

[![Glint demo: capture a window, mark it up and copy it](docs/media/glint.gif)](docs/media/glint.mp4)

Press ⌃⇧S, then:

- click a window to capture that window, even if something covers part of it
- click the empty desktop to capture the whole screen
- drag to capture an area, then adjust its edges

Draw on the shot, then press Return to copy it or ⌘S to save it.

## Drawing

| Tool | Key | Tool | Key |
|---|---|---|---|
| Select, move and resize | V | Pen | P |
| Arrow | A | Highlighter | H |
| Line | L | Text | T |
| Box | B | Numbered step | N |
| Circle | O | Blur | X |

Whatever you draw stays selected, so the size slider and colours change it straight away. Drag its grips to resize it. To pick up an older drawing, use the select tool or hold ⌘.

Other keys: ⌘D duplicates, Delete removes, the arrow keys nudge, ⌘Z undoes, and Esc cancels. Pressing the shortcut again also cancels.

Blur never uses the pixels it covers, so nobody can work out the hidden text from the image.

## Formats

Copy and Save each have their own format. Set them from the arrow beside each button, the menu bar or Settings. The arrow beside Copy can also save the shot to your folder.

- PNG, transparent background: a window keeps its rounded corners, with an optional shadow
- PNG, screenshot only: exact size, square corners, nothing around it
- JPG: the same as screenshot only, usually in a smaller file

## Memory and privacy

Glint uses about 13 MB at launch and is written in Swift with Apple's own frameworks. After a short session of real captures on an M3 Pro it settled at 36 MB, with a brief peak of 183 MB while capturing. It has no account and makes no network connections.

## Build it

You need macOS 14 or later and Apple's Command Line Tools. Full Xcode is not required.

```sh
./Scripts/build.sh
./Scripts/install.sh
```

macOS asks for Screen Recording the first time you capture.

Without a certificate the app is signed ad hoc, and macOS asks for Screen Recording again after each build. To avoid that, create a self-signed code signing certificate in Keychain Access and build with `GLINT_SIGN_ID="Your Certificate" ./Scripts/build.sh`.

Run the tests with `swift test`.

## Licence

[MIT](LICENSE)
