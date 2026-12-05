# Start Family Translator in Codex desktop

## Project and branch

- User fork: `https://github.com/Agueybana76/en-hu-translator`
- Development branch: `codex/project-workspace`, based on the current family-room handoff work.
- Windows project folder: `X:\Development\FamilyTranslator`.
- In Codex desktop, add that folder as the **primary** folder of a local Family Translator project. Codex then sees `AGENTS.md` and `.agents/skills/` in the repository root. Use the graphical app; the user does not need a terminal workflow.
- If the directory is empty, ask Codex desktop to clone the user fork **into that folder**, then switch to `codex/project-workspace`. Check that the project root contains `README.md`, `AGENTS.md`, `web/`, and `FamilyTranslator.xcodeproj` (not a second nested `en-hu-translator` directory). If the graphical app cannot clone into an existing folder, use its clone/import action and select the resulting repository folder as the primary project folder.

The existing upstream draft PR belongs to `codex/family-room-handoff`. Keep personal workspace changes on this separate branch. Work locally and push only useful checkpoints; do not enable GitHub Actions or automatic Cloudflare deployment.

## First task to paste into Codex

> Read AGENTS.md, CODEX_START.md, README.md and VALIDATION.md. Check the current branch and status. Audit the actual implementation of named simultaneous microphone streams and the optional Take microphone handoff across Swift and web. Check whether the big-screen browser display works without a TV app, and identify the exact blocker for starting and translating a room from Android without an Apple host. First report a short, concrete plan and the smallest low-cost implementation step. Then implement that step with fixture-based tests. Keep existing concurrent streams. Do not call OpenAI live, deploy Cloudflare, upload to TestFlight, or push until I explicitly request it. State which Apple checks require a Mac.

## Suggested milestones

1. Confirm on-device behavior and fix any real regressions in microphone selection, labels or browser display. Keep a small, deterministic fixture for each protocol change.
2. Design a platform-neutral room host and short-lived OpenAI credentials so Android can start a room without an Apple device. Review security and estimated hosting/API cost before enabling the service.
3. Test iOS and Android devices together, then a laptop/TV browser display. Verify EN to HU, HU to EN, duplicate room pickup and deliberate microphone takeover.

The current PWA is installable on Android and Windows as a guest; it does **not** yet host translation. The native Xcode targets require a Mac to build. A Windows Codex session can inspect and test the web part locally, while Apple builds and physical iOS/TV checks need a Mac or a connected macOS environment.
