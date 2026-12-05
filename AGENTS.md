# Family Translator: Codex project instructions

Read `README.md`, `VALIDATION.md`, and `CODEX_START.md` before changing behavior. Work in small, reviewable steps. Explain product changes to István in Hungarian, using short sentences.

## Product rules

- The room shows Hungarian speech in English and English speech in Hungarian, with the source device owner's name. The name identifies a device stream; it is not biometric speaker identification.
- Preserve independent, simultaneous named microphone streams. **Take microphone** is an optional, explicit handoff that pauses other microphones. Do not silently replace concurrent listening with a single active microphone.
- The large-screen display is a read-only browser view of the room, usable on a laptop or a TV browser, including by mirroring. No dedicated TV app may be required for this flow; the existing tvOS app can remain optional.
- A single installable app experience across iOS and Android is the goal. Today Android/Windows can join via the PWA, but hosting and translation still depend on a native Apple device. Do not describe Android hosting as implemented until it is tested.
- Preserve QR invitation, per-room names, original/translation direction, bounded history, and the existing invitation security model.

## Code map and checks

- `App/`: SwiftUI iOS/macOS app and session orchestration. `AppTV/`: optional tvOS viewer.
- `Sources/TranslatorCore/` and `Tests/TranslatorCoreTests/`: room protocol, captions, audio, deterministic core tests.
- `web/`: installable browser guest, big-screen view and Cloudflare relay. Read `web/package.json` for exact scripts.
- When changing shared protocol, audio or room ownership, use `.agents/skills/family-translator-checks/SKILL.md` and check both native and browser paths. Run `swift test` and Xcode builds on a Mac. In `web/`, run `npm ci` once, then `npm run typecheck`, `npm test`, `npm run build` for relevant changes. State plainly when an Apple build or physical-device test was unavailable.

## Costs and publishing

- Develop and test locally with fixtures first. No live OpenAI voice session, Cloudflare deploy, TestFlight upload, paid account change, or new always-on resource without István's explicit go-ahead and a rough cost estimate. Never commit API keys, tokens, credentials, recordings, or private invitations.
- Do not add automatic deployment or paid CI on push. Commit locally for checkpoints; push only when sharing a meaningful checkpoint. A GitHub push is not a deploy command. The current repo has no GitHub Actions workflow.
- Avoid unnecessary model escalation, parallel agents, broad scans and repeated full test suites. Use a capable lightweight model for routine edits; choose stronger reasoning for cross-platform audio/protocol design or security-sensitive changes. Follow an explicit user choice of model.
- Keep the project setup on the user fork's `codex/project-workspace` branch. Simon's existing draft PR is on `codex/family-room-handoff`; do not append project-specific setup to it unless asked.
