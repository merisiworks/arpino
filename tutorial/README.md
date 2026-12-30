# Arpino web tutorial

This folder builds two things from one set of scenes:

- `index.html`, the interactive tutorial at [merisi.works/pages/arpino-tutorial](https://merisi.works/pages/arpino-tutorial)
- the animated pictures in the main [README](../README.md) (`docs/media/*.svg`)

The page is a simulation. It does not control a Mac, send shortcuts or talk to Arpino. It is one self-contained file: no network requests, external fonts, analytics or packages.

## Look at it

Open `index.html` in a browser. Choose **Practice with my keyboard** to use real keys. Pause Arpino first if it is running, because a web page cannot intercept its opening keys.

## Build and test

You need Node.js 22 or later. There is nothing to install.

```sh
node build.mjs                 # write index.html
node pictures.mjs              # write docs/media/*.svg
node --test tests/*.test.mjs   # run every test
```

`index.html` and the pictures are generated files. Change their source, build both, and commit the results together. The tests fail if a picture is out of date. [CI](../.github/workflows/ci.yml) also compares `index.html` with a fresh build.

| Option | Use |
|---|---|
| `node build.mjs --out <file>` | Write the page to another file |
| `node build.mjs --audit` | Check the keyboard drawing for hidden or crossing parts, with the keys up and with every key pressed |
| `node pictures.mjs --check` | Report pictures that are out of date and write nothing |

The `tests/browser-*.test.mjs` files drive the page in headless Chrome. They are skipped if Chrome is not installed. Set `CHROME_PATH` to use another copy, or `SKIP_BROWSER=1` to skip it.

## Files

| File | Contents |
|---|---|
| `screens.mjs` | The examples as data: the keys, one frame for each key, the captions, and the letters that reach each target |
| `player.mjs` | The rules for one step through an example, by a person or by the playback |
| `figure-screens.mjs` | The drawn screens, Arpino's overlay on them, the page's styles and its script |
| `pictures.mjs` | The README pictures: the same scenes, timed with CSS animation |
| `layout.mjs` | The two keyboards, keyed by `KeyboardEvent.code` |
| `longest.mjs` | Finds the words that decide how much room a place needs |
| `build.mjs` | The keyboard drawing, the text of the page, and the build |
| `interlock.mjs`, `figure-interlock.mjs` | The model and the drawing of the checks before a click |
| `embed-height.js` | Reports the height of the page to a site that embeds it in a frame |
| `vendor/anatomy/` | The unchanged [Anatomy](https://github.com/wheresryan22/anatomy) drawing kit |

## Keep it true to the app

The tutorial must show what Arpino does. If you change a default key, a mode, a status line or a safety rule in the app, change it here in the same pull request.

- **Keys:** `tests/reference.test.mjs` reads the app's default settings and compares them with the key reference on the page.
- **Letters:** `screens.mjs` calculates grid letters and Quick Mode labels from the position of each target. If you move a button in a drawing, its keys change with it.
- **Captions:** a caption must ask for the same key that the example expects. The tests compare the two.
- **Other keys:** an example follows one path. For a key that is not on it, the page can say what the app would do. Add such a sentence only after you check it against the app's source. The sentences are in the `also` table in `screens.mjs`.
- **Pointer:** the pointer in a drawing moves only when the app would move it.

The drawings simplify the overlay and shorten its messages. The page says so. The apps in the drawings are not real products.

## How the page behaves

Keep these rules when you change the page:

- Nothing takes focus when the page loads, and nothing moves focus by itself.
- Nothing on the page moves when its words change. A place whose words change keeps the room of its longest words (`data-longest`).
- Real keys reach an example only while the keyboard drawing has focus. Tab always leaves it.
- Letters are read by their position on the keyboard, as in the app. If a wrong key prints another letter than the US one, the answer does not name a letter. It points to the yellow key.
- A choice or a control stops the playback. Only **Play** starts it again. If the playback was paused, and the opening key is then the first key that a person presses, the example begins. After Back, Next, a step card or a key of the strip, it does not.
- With Reduce Motion on, nothing moves until someone presses **Play**.
- An opening tap and the Space of Free Mode count when the key comes up, as in the app. The other keys count at once. In the app, a key that clicks also waits for its release. The page does not show that.
- Auto-repeat, key combinations and text composition never move an example.
- One polite status announces the result of each action. The playback announces nothing.

## Notices

The Anatomy kit has the MIT license. Its [license](vendor/anatomy/LICENSE) and [source revision](vendor/anatomy/UPSTREAM.md) are in this folder, and the built page carries the notice. The rest of the tutorial has the same [license](../LICENSE) as Arpino. The license does not cover the Arpino and Merisi Works names and logos.
