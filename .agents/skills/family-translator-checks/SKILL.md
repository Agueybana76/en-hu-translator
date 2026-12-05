---
name: family-translator-checks
description: Check Family Translator room, microphone, captions, QR invitations, and cross-platform changes with low-cost local tests. Use when changing audio, room ownership, relay protocol, speaker labels, or preparing a release.
---

# Check Family Translator changes

1. Read the relevant sections of `README.md`, `VALIDATION.md`, and `AGENTS.md`. Identify whether the change touches `App/`, `AppTV/`, `Sources/TranslatorCore/`, or `web/`.
2. Write down the product invariant being changed. Keep named simultaneous device streams and optional explicit **Take microphone**. A device label is not voice recognition. Keep the browser big-screen view independent of a TV installation.
3. For shared wire events, trace producer and consumer in native app, browser guest, optional TV viewer, and relay. Cover late join, disconnect, backgrounding, duplicate audio pickup, and an expired QR link where relevant.
4. Prefer deterministic PCM, caption and protocol fixtures. For browser changes, run `npm run typecheck`, `npm test`, `npm run build` from `web/` after dependencies are installed. On a Mac, run `swift test` and the affected Xcode targets. Do not claim Windows can run Xcode.
5. Report what passed, what was not tested, and any new live-test or hosting cost. Before a real GPT-Live session or deployment, estimate expected spend and obtain explicit approval; keep credentials out of files and logs.

Use the current official OpenAI API documentation for changing voice-session events or pricing; do not rely on an old copied price. The OpenAI documentation skill or official docs integration can help with that check without adding a new runtime dependency to the app.
