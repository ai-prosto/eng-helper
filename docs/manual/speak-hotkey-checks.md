# Manual checks — ⌥⇧S speaks the selection

Build and install first:

```sh
./Scripts/make-app.sh
open /Applications/EngHelper.app
```

Accessibility must already be granted (the `⌥⇧D` checks cover the
grant flow; `⌥⇧S` shares it).

## The selection is spoken in place

1. In Safari or Notes, select one or two English sentences.
2. Press `⌥⇧S`.
3. **Expect:** the sentences are read aloud in order with the system
   voice.
4. **Expect:** the popover does not open, EngHelper does not become
   the frontmost app, and the selection stays in place.

- [ ] PASS

## Nothing is saved

1. Note the modification time of
   `~/Library/Application Support/EngHelper/vocabulary.json`.
2. Select a sentence containing an unfamiliar word and press `⌥⇧S`.
3. **Expect:** the file is unchanged — speaking saves nothing.

- [ ] PASS

## No selection — one beep, nothing else

1. Click into an empty spot so nothing is selected.
2. Press `⌥⇧S`.
3. **Expect:** a single system beep; no popover, no speech, no error.

- [ ] PASS

## Both hotkeys coexist

1. Select a single word and press `⌥⇧D`.
2. **Expect:** the popover opens with the word's card, as before.
3. Close the popover, select a sentence, press `⌥⇧S`.
4. **Expect:** the sentence is spoken with the popover closed.
5. Press `⌥⇧S` again mid-speech with another selection.
6. **Expect:** the previous speech stops and the new selection plays.

- [ ] PASS

## Result

All four checks green → the speak-hotkey milestone passes manually.
