# Manual checks — LLM-generated quiz distractors

Build and install first (the Claude Code CLI must be installed and
logged in — `claude -p "say hi"` in a terminal should answer):

```sh
./Scripts/make-app.sh
open /Applications/EngHelper.app
```

## A new word gets distractors in the background

1. Look up a word you have not saved before (popover or `⌥⇧D`).
2. Within ~a minute, open
   `~/Library/Application Support/EngHelper/vocabulary.json` and find
   the word's entry.
3. **Expect:** the entry has `llmDistractors` with 3 short glosses,
   plausible in style but wrong for the word.

- [ ] PASS

## A tiny vocabulary is quizzable

1. Move the vocabulary file aside (quit the app first), relaunch, and
   save **one** word.
2. Wait for its `llmDistractors` to appear (previous check).
3. Open the **Review** tab and start the quiz.
4. **Expect:** a question for that word with 4 options — the right
   gloss plus the 3 generated ones; before this feature the tab said
   to add more words.
5. Restore your vocabulary file afterwards (quit the app, move it
   back, relaunch).

- [ ] PASS

## Launch tops up older words

1. With several saved words lacking `llmDistractors` (e.g. the restored
   vocabulary from before this feature), relaunch the app.
2. **Expect:** within a few minutes, up to 10 active words gain
   `llmDistractors` in the file; mastered words are skipped.

- [ ] PASS

## Without the CLI the feature is off, quiz still works

1. Rename the `claude` binary away temporarily (or test on a machine
   without Claude Code), relaunch, and save a new word.
2. **Expect:** no errors anywhere; the entry stays without
   `llmDistractors`; the quiz still builds from your own glosses when
   there are enough. Restore the binary afterwards.

- [ ] PASS

## Result

All four checks green → the LLM-distractor milestone passes manually.
