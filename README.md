# Eng Helper

A lightweight macOS menu bar app for learning English vocabulary.
It looks up and pronounces words, keeps them in a personal vocabulary
list, reads short passages aloud, and quizzes you on recent words with
a simple streak-based repetition routine.

## Features

### Look up a word
- Click the menu bar icon and type a word, or select a word in **any**
  app and press the global hotkey `⌥⇧D`.
- A card appears with the IPA transcription, a short gloss, and all
  common meanings grouped by part of speech, each with an example when
  the dictionary has one.
- The word is pronounced automatically (replay button on the card).
- Data comes from the [Free Dictionary API](https://dictionaryapi.dev/);
  no API key needed.
- Every looked-up word is saved to your vocabulary; saved cards reopen
  offline, straight from disk.

### Read sentences aloud
- Select text in **any** app and press `⌥⇧S` — it is read aloud on the
  spot, without opening the popover. Nothing is saved.
- Or right-click the selection → **Services → Speak with EngHelper** —
  the same speech without the hotkey, and it needs no Accessibility
  grant (the system passes the text itself).
- Or paste 1–4 sentences into the popover's sentences field and have
  them read aloud with the system voice.
- Tip: download a premium English voice (e.g. *Zoe*, *Evan*) in
  *System Settings → Accessibility → Spoken Content* for better quality.

### Review quiz
- **Three times a day** (09:00, 14:00, 20:00) a system notification
  reminds you: *Time to review — N words waiting*. Clicking it opens
  the quiz. Only one reminder is ever pending, so sessions missed while
  the Mac slept collapse into a single notification; with nothing left
  to review, no reminder fires.
- The **Review** tab in the popover quizzes you on the 10 most recently
  added active words — with or without the reminder.
- Each question shows a word (spoken aloud, replayable) and **4 glosses**;
  pick the right one. Wrong options are glosses of other words in your
  own vocabulary, topped up with **LLM-generated distractors** so even
  a vocabulary of one word is quizzable.
- Distractors are generated in the background by the Claude Code CLI
  (`claude -p`, your Claude subscription — no API key): a new word gets
  its three wrong glosses right after it is saved, and each launch tops
  up a few words that have none yet. Without the CLI installed the
  feature is simply off and the quiz works from your own glosses alone.
- Every answer is saved immediately — closing the popover mid-session
  loses nothing.

Repetition rules:

| Event | Effect |
|---|---|
| Correct answer | `streak += 1` |
| Wrong answer | `streak = 0` |
| `streak` reaches **5** | word is **mastered** and leaves the rotation |

Mastered words stay in the list (marked ✓) and still serve as quiz
distractors.

### Move between machines, merge vocabularies
- **… → Export Vocabulary…** writes the whole vocabulary to a JSON file.
- **… → Import & Merge…** merges such a file into the current
  vocabulary. Words are matched ignoring case; for a matched word the
  result keeps the earliest added date, the best review progress
  (mastered beats any streak, otherwise the larger streak), the latest
  review date, and the card of whichever side was used more recently.
- Migration is just: export there, import here. Copying
  `~/Library/Application Support/EngHelper/vocabulary.json` by hand
  works too — the exported file is the same format.

## Storage

One human-readable JSON file:
`~/Library/Application Support/EngHelper/vocabulary.json` — a
pretty-printed array of entries:

```json
{
  "word" : "serendipity",
  "ipa" : "/ˌser.ənˈdɪp.ə.ti/",
  "gloss" : "finding something good by chance",
  "meanings" : [ { "partOfSpeech" : "noun", "definitions" : [ … ] } ],
  "addedAt" : "2026-11-18T12:00:00Z",
  "streak" : 2,
  "lastReviewedAt" : "2026-12-12T09:00:00Z",
  "llmDistractors" : [ "a small sailing boat", … ]
}
```

`streak`, `masteredAt` and `lastReviewedAt` are the quiz's review
state; `llmDistractors` holds the generated wrong glosses. Files
written before these fields existed load fine without them.

## Architecture

Swift Package (no Xcode project):

- **`EngHelperKit`** — all logic, unit-tested: dictionary lookup and
  parsing, the vocabulary store and merge, the quiz engine and session
  model, sentence splitting, the popover state machine.
- **`EngHelperApp`** — thin AppKit/SwiftUI glue: status item, popover,
  global hotkey (Carbon), selection capture (AX + ⌘C fallback),
  `AVSpeechSynthesizer`.

## Building

```sh
swift build                 # debug build
Scripts/make-app.sh         # release → build/EngHelper.app → /Applications
```

The app is ad-hoc signed so the Accessibility grant (needed for `⌥⇧D`
selection capture) persists across rebuilds. On first launch it also
asks for Notification permission, used by the review reminders; both
need the real bundle, so a bare `swift run` binary has neither.

### Tests

```sh
.venv/bin/pytest tests      # the full suite (wraps `swift test`)
```

With Command Line Tools only (no Xcode), a bare `swift test` fails to
load the Swift Testing macros; the pytest bridge passes the plugin
explicitly. Manual checklists for the UI-only behaviours live in
`docs/manual/`.

## Requirements

- macOS 14 (Sonoma) or later, Apple Silicon or Intel
- Swift 5.10+ toolchain (Command Line Tools are enough)

## Roadmap

1. ~~Menu bar shell, speech, word lookup, vocabulary list~~ ✅
2. ~~Global hotkey and selected-text capture~~ ✅
3. ~~Quiz engine and repetition rules~~ ✅
4. ~~Vocabulary export / import with merge~~ ✅
5. ~~Scheduled review notifications (3×/day, missed sessions collapse)~~ ✅
6. ~~`⌥⇧S` hotkey and Services menu item to speak selected text~~ ✅
7. ~~LLM-generated distractors for small vocabularies~~ ✅ (via the
   Claude Code CLI; an alternative `DistractorGenerating` implementation
   over the Claude API with a key stored in Application Support is
   planned for machines without Claude Code)
8. Settings (hotkeys, voice, review times, quiz size); stats view

## License

TBD
