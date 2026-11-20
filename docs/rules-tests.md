# Database rules tests

`rules-tests/` checks `database.rules.json` against the Realtime Database emulator.

Run it:

```
cd rules-tests
npm ci
npm test
```

You need Node 18+ and Java 11+ (the emulator is a jar; firebase-tools downloads it the first time). `npm test` starts the emulator with `firebase emulators:exec`, runs `node --test rules.test.js`, and stops it. The test loads `../database.rules.json` itself, so `firebase.json` only sets the emulator port.

What is covered: owner and member read/write of a household, non-members blocked, a linked fridge screen limited to its owner's household, signed-out users blocked, invites and memberships, the sensor-only `bme` writes, and that the old shared top-level paths (`fridge_items`, `status`, `alerts`, `events`) are closed.

CI runs this as the `rules-tests` job on every PR.
