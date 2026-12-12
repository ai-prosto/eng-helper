# Manual checks — "Speak with EngHelper" Services item

Build and install first:

```sh
./Scripts/make-app.sh
open /Applications/EngHelper.app
```

The system scans `/Applications` for `NSServices` entries; the item
appears after the app has been installed and launched once
(`make-app.sh` quits a running old copy itself). If it does not show
up:

1. Check it is enabled in *System Settings → Keyboard → Keyboard
   Shortcuts… → Services → Text* (new items are usually on by default).
2. Force a rescan of the services cache:
   `/System/Library/CoreServices/pbs -update`, then reopen the menu.
3. Log out and back in as a last resort.

## The item appears for text selections

1. In Safari or Notes, select one or two English sentences.
2. Right-click the selection and open **Services** (or the application
   menu → **Services**).
3. **Expect:** **Speak with EngHelper** is listed.
4. Clear the selection and open the same menu on empty space.
5. **Expect:** the item is absent or disabled — it takes text only.

- [ ] PASS

## The selection is spoken in place

1. Select a sentence, right-click → **Services → Speak with EngHelper**.
2. **Expect:** the sentence is read aloud with the system voice; the
   popover does not open and EngHelper does not become frontmost.
3. Invoke it again mid-speech with another selection.
4. **Expect:** the previous speech stops and the new selection plays.

- [ ] PASS

## No Accessibility needed, nothing saved

1. In *System Settings → Privacy & Security → Accessibility*, toggle
   EngHelper **off** temporarily.
2. Select a sentence and use **Services → Speak with EngHelper**.
3. **Expect:** it is spoken anyway — the text comes from the system,
   not from the Accessibility API (`⌥⇧S` would show the grant hint).
4. **Expect:** `~/Library/Application Support/EngHelper/vocabulary.json`
   is unchanged — speaking saves nothing.
5. Toggle Accessibility back **on**.

- [ ] PASS

## Result

All three checks green → the Services menu item passes manually.
