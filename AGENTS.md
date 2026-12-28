# For coding agents

Nosh is an iPhone app for one person's restaurants and notes. Read [CONTRIBUTING.md](CONTRIBUTING.md) too: its scope and data rules apply to you.

## Layout

- `Core/`: Swift package with no interface code: file format, merging, sync, place matching, pairing links. Tests are in `Core/Tests`.
- `App/`: the SwiftUI app. `Model/` holds state and system services, `Views/` the screens, `Resources/` the bundled places and notices.
- `server/`: installs the sync server (Restauranteer, a separate project) and serves the pairing page.
- `scripts/`: demo server, place data, screenshots, and the maintainer's release.
- `docs/demo/`: made-up restaurants for the demo and pictures.
- `project.yml` makes `Nosh.xcodeproj` and `App/Info.plist`. Edit it, not the project.

## Commands

```sh
swift test --package-path Core
(cd server && npm ci && npm test)
xcodegen generate
xcodebuild -project Nosh.xcodeproj -scheme Nosh -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

## Rules

- Run the checks for what you changed, and report what you did not test.
- Edits to a restaurant file must leave everything else in it byte for byte the same. Sync must never lose a note.
- `Core/Tests/NoshCoreTests/Fixtures` comes from Restauranteer. Don't edit it to make a test pass.
- Never store Google or Apple place data, except Apple's place ID.
- Never commit or print tokens, pairing links, signing details, or real notes and places. Use made-up data.
- Don't run `server/install.sh`, `server/pair-link.sh` or `scripts/release.sh` unless asked. They change the person's own Mac, Tailscale or Apple account. Use `scripts/demo-server.mjs` instead.
- Don't add accounts, sharing or social features.
- Keep changes small. Tell the person to say in the pull request that AI helped.
