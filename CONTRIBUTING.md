# Contributing

Nosh is an early work in progress, so small fixes, bug reports and simplifications all help. For anything larger, open an issue first so we can agree on it before you spend time.

## Set up

Follow [Build and test](README.md#build-and-test). You don't need an Apple account, or a server for most changes. For changes to sync or pairing, use the [demo server](README.md#try-it-with-the-demo-server).

## Pull requests

- Keep each one small and about one thing.
- Run the core tests, the server tests and the simulator build. The same checks run on GitHub.
- Add or change a test when you change the file format, merging, sync or pairing.
- For a visible change, say how you tried it and add a picture.
- Match the code around it, and avoid new dependencies unless they clearly earn their place.

## What fits

Nosh is for one person's restaurants and notes. Writing a note should stay the quickest thing to do. Accounts, sharing, friends, feeds and recommendations are out of scope.

## Data rules

- Don't store Google or Apple place data in files. The only exception is Apple's place ID. Saved details come from Overture Maps, OpenStreetMap or the person using the app.
- Keep files compatible with Restauranteer, and keep anything in a file that Nosh doesn't understand.
- Use made-up restaurants, notes and addresses in tests, issues and pictures. Never include tokens, pairing links, real notes, or your own location.
- Copied code or data needs a compatible license and an entry in `App/Resources/THIRD_PARTY_NOTICES.md`.

## AI-assisted contributions

These are welcome. You are responsible for what you send: read the whole change, test it, and be ready to explain it. Say in the pull request that AI helped, and with what. [AGENTS.md](AGENTS.md) has the instructions for coding agents.

By contributing you agree that your work is under the [MIT License](LICENSE). Everyone here follows the [Code of Conduct](CODE_OF_CONDUCT.md).
