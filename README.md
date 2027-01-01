# Nosh

An iPhone app for finding restaurants and keeping your own notes about them. The notes are Markdown files that stay on your phone and your Mac.

> **Work in progress.** The main parts work, but Nosh has not been refined yet. Expect rough edges. The file format, the sync and the settings may change without a migration, so keep a backup of your notes.

<p>
  <img src="docs/screenshots/nearby.jpg" width="160" alt="Nearby: three saved restaurants with notes, ratings and distances, then others around here with a button to save each">
  <img src="docs/screenshots/places.jpg" width="160" alt="Places as a list, with search and a filter for All, Want to try and Been there">
  <img src="docs/screenshots/map.jpg" width="160" alt="Places as a map of San Francisco with a pin for each saved restaurant">
  <img src="docs/screenshots/place.jpg" width="160" alt="A restaurant: notes, Want to try or Been there, a star rating, and a visit with its dishes">
  <img src="docs/screenshots/place-maps.jpg" width="160" alt="The same restaurant further down: its map and address, Open in Apple Maps and Open in Google Maps">
</p>

- **Nearby** shows your saved places around you, then other restaurants you can save with one tap. Typing searches by name, and the arrow at the top left picks another area.
- **Places** lists everything saved, as a list or a map, with search and a Want to try / Been there filter.
- A place has notes, and optionally a status, a rating and visits with dishes.
- The phone keeps a full copy, works offline, and syncs with a server on your Mac.

Nosh is for one person's restaurants. Accounts, sharing and social features are out of scope.

Contributions are welcome, including AI-assisted ones. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Build and test

You need a Mac with Xcode 26 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and Node 24 for the server parts. The app runs on iOS 26 or later. Nothing here needs an Apple account:

```sh
swift test --package-path Core        # file format, merging and sync
(cd server && npm ci && npm test)     # the pairing page

xcodegen generate                     # makes Nosh.xcodeproj; repeat after adding files
xcodebuild -project Nosh.xcodeproj -scheme Nosh -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

Or open `Nosh.xcodeproj` and run it in a simulator. Without a server the app still finds and saves restaurants, on the phone only.

**On your iPhone:** copy `Local.xcconfig.example` to `Local.xcconfig`, fill in your team ID and a bundle ID of your own, run `xcodegen generate`, then run the app from Xcode.

## Try it with the demo server

The server is [Restauranteer](https://github.com/adamXbot/restauranteer), a separate project. Nosh is tested with commit `3df85b8`. Build it once, with the same Node you will run it with:

```sh
git clone https://github.com/adamXbot/restauranteer ../restauranteer
(cd ../restauranteer && git checkout 3df85b8 && npx pnpm@11.1.3 install --frozen-lockfile && npx pnpm@11.1.3 run build)
export NOSH_CHECKOUT="$(cd ../restauranteer && pwd)"
```

The demo server uses the made-up restaurants in `docs/demo`, with its own throwaway folder and token, and is reachable only from your Mac. Leave it running:

```sh
node scripts/demo-server.mjs /tmp/nosh-demo
```

In another terminal, with a simulator booted and the app built as above:

```sh
xcrun simctl keychain booted add-root-cert /tmp/nosh-demo/cert.pem
xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/Nosh.app
xcrun simctl openurl booted "$(cat /tmp/nosh-demo/link.txt)"
```

Tap Open, and Places shows 8 restaurants. Stop the server with Control-C and delete `/tmp/nosh-demo` when done.

## Run your own server

This keeps your real notes on your Mac and offers them to your iPhone over [Tailscale](https://tailscale.com), never the public internet. Both devices need to be on your tailnet, with HTTPS certificates turned on for it. Build Restauranteer as above, then:

```sh
NOSH_VAULT="$HOME/Restaurants" server/install.sh      # again after an update; "uninstall" removes it
server/pair-link.sh                                   # --new replaces the link
```

`install.sh` sets up login services with launchd and adds two paths to `tailscale serve` on port 8798: the token-protected sync API and the pairing page. Restauranteer's own web pages have no login, so they stay on the Mac at http://127.0.0.1:18788. Set `NOSH_PORT` when running `install.sh` to use another local port; the address on the phone stays the same. The token is created in `~/.config/nosh/server.env`, and the log is `~/Library/Logs/nosh-server.log`. The services run from this folder, so keep it in place.

Tap the pairing link on the iPhone, or open it on a computer and scan the code with the iPhone's camera. It works until you replace it, and anyone who has it and is on your tailnet can connect, so treat it like a password.

## The files

One file per restaurant in `Restaurants/`, in [Restauranteer's](https://github.com/adamXbot/restauranteer) format. A person, a script or an AI can edit them; changes show in the app within 20 seconds while it is open.

```markdown
---
name: Copper Fig
suburb: North Beach      # the area
cuisine:
  - Mediterranean
status: been_there       # or want_to_try, or leave it out
rating: 3
---
## Notes

Good for a group.

## Visits

### 2026-11-14

**Food:** ★★★☆☆
- **Lamb flatbread** ★★★☆☆ — share one
```

Only `name` is needed. Leave out `lat` and `lng` rather than guessing: the map screen lists places without a location and finds them. `status` is this app's own key; Restauranteer keeps it but doesn't show it.

When the phone and the Mac both change a file, each field merges on its own (the phone wins a tie) and text merges by line, keeping both versions of a line changed on both sides.

## Where restaurant details come from

Apple Maps does the searching. Its terms allow storing only the place ID, so nothing else from it is written to a file. Saved addresses, coordinates, phones and websites come from:

1. [Overture Maps](https://overturemaps.org), bundled for the Bay Area. `scripts/update-places.py` refreshes it or covers another area.
2. [OpenStreetMap](https://www.openstreetmap.org/copyright) through Nominatim elsewhere. Its [usage policy](https://operations.osmfoundation.org/policies/nominatim/) allows light personal use only: one request a second at most, no autocomplete, no bulk lookups. If you give the app to more people, run your own server and set it in Settings.
3. A pin you drop.

Outside the Bay Area, build your own list with `scripts/update-places.py`, or rely on OpenStreetMap.

## Known limits

- iPhone only, and the server scripts are for macOS only.
- The bundled restaurant list covers the San Francisco Bay Area and gets out of date.
- One server and one token. There are no separate users.
- Name, area and cuisine can't be edited in the app after saving. Edit the file instead.
- There are no automated interface tests.

`scripts/release.sh` is the maintainer's TestFlight upload. To use it for your own copy, see `scripts/release.env.example` and change the bundle ID and profile name in `scripts/export-options.plist` and `project.yml`. `scripts/screenshots.sh` retakes the pictures above.

## License

The code is under the [MIT License](LICENSE). The bundled place data in `App/Resources/places.tsv` and the third-party parts are not: they keep their own terms, listed in [THIRD_PARTY_NOTICES.md](App/Resources/THIRD_PARTY_NOTICES.md).
