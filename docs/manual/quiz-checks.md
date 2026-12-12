# Manual checks — review quiz and vocabulary transfer

Build and install first:

```sh
./Scripts/make-app.sh
open /Applications/EngHelper.app
```

The vocabulary file referred to below is
`~/Library/Application Support/EngHelper/vocabulary.json`.
The quiz needs at least four saved words with different glosses —
save a few first (e.g. `apple`, `river`, `cloud`, `candle`, `anchor`).

## The Review tab runs a quiz over recent words

1. Open the popover and switch to the **Review** tab.
2. **Expect:** the tab title shows the number of active words, and the
   idle zone offers **Start quiz**.
3. Press **Start quiz**.
4. **Expect:** a question appears — `Word 1 of N`, the word in bold —
   and the word is spoken aloud once.
5. Press the 🔊 button.
6. **Expect:** the word is spoken again.
7. **Expect:** four answer buttons, each a gloss; exactly one is the
   quizzed word's own gloss, the others belong to other saved words.

- [ ] PASS

## Answers give instant feedback and persist immediately

1. Answer one question correctly.
2. **Expect:** the right option gets a green checkmark; a **Next**
   button appears; the options stop reacting to clicks.
3. Open the vocabulary file in a text editor.
4. **Expect:** the answered word now has `"streak" : 1` and a
   `lastReviewedAt` date — before the session is over.
5. Press **Next** and answer the next question wrong.
6. **Expect:** the picked option gets a red cross, the right one a
   green checkmark; in the file that word's streak is `0`.

- [ ] PASS

## A session survives the popover closing

1. Start a quiz, answer one question, and click somewhere outside the
   popover so it closes.
2. Reopen the popover.
3. **Expect:** the Review tab still shows the session where it was —
   same question number, same word.

- [ ] PASS

## Five correct answers master a word

1. Pick one word and finish five sessions answering it correctly each
   time (or pre-set its `"streak"` to `4` in the file while the app is
   not running, then answer it correctly once).
2. **Expect:** the session summary lists it under `Mastered:`.
3. **Expect:** in the Words tab the word shows a small ✓ seal in the
   saved list.
4. Start a new quiz.
5. **Expect:** the mastered word is no longer asked, and the Review
   count went down by one.

- [ ] PASS

## Export writes a portable vocabulary file

1. Press **… → Export Vocabulary…** at the bottom of the popover and
   save to the Desktop.
2. **Expect:** the bottom line reads `Exported N words`.
3. Open the exported file.
4. **Expect:** the same JSON array as the live vocabulary file,
   review fields included.

- [ ] PASS

## Import merges a vocabulary without losing progress

1. Export the vocabulary, then edit the exported copy: change one
   existing word's `"streak"` to a higher value, and add one new word
   entry (copy an existing block, change `"word"` and `"gloss"`).
2. Press **… → Import & Merge…** and pick the edited file.
3. **Expect:** the bottom line reads `Imported 1 new, merged 1`.
4. **Expect:** the list shows the new word; in the live file the
   existing word carries the higher streak.
5. Import a non-vocabulary JSON (e.g. `{}` in a file).
6. **Expect:** the line reads `Import failed — not a vocabulary file?`
   and the vocabulary is unchanged.

- [ ] PASS

## Result

All six checks green → the quiz and transfer milestone passes manually.
