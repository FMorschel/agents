---
name: check-sibling-triggers
description: "Use before implementing, planning or writing requirements for a change that attaches behavior to an operation (warn, confirm, validate, log, save or refresh when something is stopped, restarted, deleted, saved, closed or left), including a plain request like 'add a warning to this button', and when the user asks for a behavior another entry point already got ('do the same for the stop button'). Finds the other paths that perform the same operation and asks whether the rule covers them. For whether a UI pattern is applied to every instance of a widget, use `sweep-app-for-ui-pattern`."
---

## Checking sibling triggers

Before editing existing code, load the `preserve-existing-code` skill, even for a one-line change.

A behavior requested for one entry point is often a rule about the operation behind it. Find that out before building it for one place.

1. **Name the operation and the behavior** separately: operation "restart the server", behavior "warn the players who are online".
   Then **broaden the operation** to the ones it is made of or shares an effect with, and ask which one the behavior really depends on. A restart is a stop and a start: a warning about players being disconnected belongs to every stop, while a check that the new settings are valid belongs to every start. Likewise, a move includes a delete, a save-and-close includes a save and a close.
2. **Find every path that performs the operation or the broader ones**, from the code, not from memory: search the callers of the method, command or endpoint behind it. Include buttons, menu entries, shortcuts, flows that include the operation (a world swap that restarts), automation and agent actions, and background or shutdown paths.
3. **Look for an existing version of the behavior** (a dialog, a confirmation, a countdown, a validator) that can be reused. Say what you found.
4. **Ask whether the rule covers the other paths**, listing each one and saying which already have the behavior: "Warn players before the restart on a world swap only, or before every stop or restart (Stop button, Restart button, deploy, shutdown)?" Don't ask when the request already says which paths it covers, or only one path exists.
5. **Apply the answer.** Until the user includes them, the other paths stay out of the change. If they do, state the rule about the operation ("whenever the server is stopped"), not the one entry point, and implement it once in a place those paths share, moving an existing copy there.

When the user asks for the same behavior on a second path, don't copy it: run steps 1 to 5, so the remaining paths are settled in one question.

In requirements work, the question goes under "Open questions", starting with `Sibling triggers:`, reusable behavior goes under "Architecture impact", and the answer shapes the FRs and the MVC.
