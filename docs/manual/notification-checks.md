# Manual checks — review reminders

Build and install first (notifications need the real bundle — a bare
`swift run` binary has none):

```sh
./Scripts/make-app.sh
open /Applications/EngHelper.app
```

Save at least one word before starting. To avoid waiting for 09:00 /
14:00 / 20:00, most checks temporarily shift the Mac's clock or rely on
the pending-request inspection in the first check.

## Authorization is requested once, reminders are aimed at launch

1. Launch the app for the first time (or after
   `System Settings → Notifications → EngHelper → Reset`).
2. **Expect:** the system asks to allow notifications from EngHelper.
3. Allow them.
4. **Expect:** no notification fires immediately; one is pending for
   the next of 09:00 / 14:00 / 20:00.

- [ ] PASS

## The reminder fires at a slot and names the due words

1. Set the Mac's clock a minute before the next slot (or wait for it).
2. **Expect:** at the slot a banner appears: *Time to review — N words
   waiting in EngHelper*, where N is the number of non-mastered words.
3. **Expect:** the banner shows even though the app is running.

- [ ] PASS

## Clicking the reminder opens the quiz

1. Click the banner (or the notification in Notification Center).
2. **Expect:** the popover opens on the **Review** tab with a quiz
   session already running — first question shown and spoken.
3. If a session was already underway, **expect** it to continue where
   it was instead of restarting.

- [ ] PASS

## Missed sessions collapse into one notification

1. Let two slots pass without clicking (e.g. close the lid over
   09:00 and 14:00, or shift the clock past both).
2. **Expect:** Notification Center holds a single EngHelper reminder,
   not one per missed slot.

- [ ] PASS

## Nothing to review — no reminder

1. Master every word (or start with an empty vocabulary).
2. Close the popover once (the reminder re-aims on close).
3. **Expect:** no EngHelper notification fires at the next slot.
4. Look up a new word, close the popover.
5. **Expect:** the reminder is armed again for the following slot.

- [ ] PASS

## Result

All five checks green → the reminders milestone passes manually.
