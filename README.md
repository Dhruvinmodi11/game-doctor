# Game Doctor

Finds out why a PC game crashes or runs badly on Windows, shows its evidence, and offers safe fixes.

Plain PowerShell. No install, no background service, no telemetry. Administrator rights are not needed
(Windows may ask for them if you choose to install the Visual C++ runtime).

## Start

Double-click `GameDoctor.cmd`. Steam and Epic games are listed automatically; you can paste any other game folder.

| Want | Command |
|---|---|
| Check one game (changes nothing) | `.\GameDoctor.cmd -Game "D:\Games\My Game"` |
| Report as JSON, names removed | add `-Json` |
| Plain-language summary from local Ollama | add `-Explain` |
| Watch 30 minutes of play (NVIDIA) | `.\GameDoctor.cmd -Watch 30` |
| Undo the last change | `.\GameDoctor.cmd -Undo` |

To compare CapFrameX captures, run this in PowerShell with at least three runs per side:
`.\GameDoctor.ps1 -Before a1.json,a2.json,a3.json -After b1.json,b2.json,b3.json`

## What it checks

Crash codes and faulting files, freezes, graphics driver resets, hardware and disk errors, memory, heat and
throttling, wrong graphics card on laptops, AI models using video memory, missing runtimes, overlays, anti-cheat
conflicts, pending restarts, battery power, and what was installed shortly before the first recorded crash.

## Promises

- A check that fails is listed as **not checked**, never as "no problem".
- Confidence labels rank evidence. They are not probabilities.
- Fixes show a preview and ask first. Settings changes are journaled, verified and can be undone.
- Undo refuses to overwrite a setting that changed after the fix.
- Rules are JSON data and cannot run code. AI text cannot apply fixes, and cloud models are refused.
- It never turns off security features, touches game files or injects anything into a game.

Reports have your user and PC name removed, but game paths and event details remain. Read a report before sharing it.

## Design

`Evidence` (read-only facts) -> `Rules` (JSON) -> ranked findings -> `Fixes` (preview, journal, verify, undo).
Tests: `powershell -File tests\Run-Tests.ps1`

MIT licensed. See [CONTRIBUTING.md](CONTRIBUTING.md) to add a rule.
