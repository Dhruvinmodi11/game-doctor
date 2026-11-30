# Contributing

Add a rule to a `.json` file in `rules/`, add a test in `tests/Run-Tests.ps1`, then run the tests.

- `when`: every condition must be true. `boost`: adds or removes points when true.
- Operators: `eq ne gt ge lt le in match`. Facts are listed in `src/Evidence.ps1`.
- `base`: 1-95. Use 75 or more only when the evidence points directly at the cause.
- `fixes`: only built-in fix names. A new fix needs a preview, verification and, for settings, undo.
- `why` may show a fact with `{fact.name}`.

Not accepted: turning off security features, bypassing DRM or anti-cheat, running code from rules, or telemetry.
Remove personal details from any report you attach.
