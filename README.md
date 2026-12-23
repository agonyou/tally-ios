# Tally (iOS)

A store-operations demo on Couchbase Mobile. A crew counts stock on an iPhone by voice, text, photo
or barcode; every count is a Couchbase Lite document on the device, so it works with no signal.
Devices sync with each other peer-to-peer and with Couchbase Capella through App Services, where
access rules decide what each person's device receives.

**To run it yourself on a free Capella cluster, follow
[`docs/capella-free-tier-setup.md`](./docs/capella-free-tier-setup.md).** About an hour, no cost.

| Folder | What |
|---|---|
| `ios/` | The Xcode project, and the scripts that create, load and remove the Capella backend. Details in [`ios/README.md`](./ios/README.md). |
| `capella/sync-functions/` | The App Services access rules, one per collection. `ios/setup-capella.sh` uploads them. |
| `capella/seed/` | One made-up sample store. `ios/seed-store-data.sh` loads it. |
| `capella/tests/` | Tests for the access rules and the sample data: `node --test capella/tests/*.test.mjs` (Node 20+). |
| `docs/` | The setup guide, printable barcodes and bay QR codes, and the app icon. |

## What it shows

- **Offline first.** Counting, product lookup (by name and by meaning, with an on-device vector
  index) and the store's stock all work in airplane mode and sync when the connection returns.
- **Sync with access control.** A store's crew gets that store's stock and deliveries; a driver
  gets only their own truck; the manager sees everything. The rules are plain JavaScript with tests.
- **Peer-to-peer.** Two devices sync counts directly over Wi-Fi or Bluetooth, with no cloud.
- **On-device AI.** Apple's Foundation Models turn speech and text into rows and write the shift
  summary. No model key is stored on the phone.
- **Agent workflows over the same data.** In the full demo, [Celios Nomad](https://nomad.celiosai.com)
  workflows read the same Capella collections and draft orders, transfers and alerts; a person
  approves each one before it is saved, and the result syncs to the store's phone. Nomad is not
  included here: the sample data carries four example proposals so those screens are populated.

## Quick start

```bash
git clone https://github.com/agonyou/tally-ios.git
cd tally-ios
open ios/InventoryCount.xcodeproj   # File → Packages → Resolve Package Versions, then Cmd+R
```

With no backend the app runs on its own and peer-to-peer; add the `-tallyDemo` launch argument for
sample rows. For cloud sync:

```bash
cd ios
cp provision.env.example provision.env      # paste your Capella API secret into CB_API_KEY
source provision.env && ./setup-capella.sh  # creates the free-tier backend, 20 to 45 minutes
source provision.env && ./seed-store-data.sh
```

Then sign in as `bob` with crew `store-001`. The guide explains each step and what to expect.

## Prerequisites

- A Mac with Xcode 26.x and an iOS 26 simulator, or an iPhone with Apple Intelligence (the on-device model needs it).
- An Apple developer team only for running on a real iPhone.
- For cloud sync: a Capella account (the free tier is enough), plus `jq` and `curl`.
- Node 20+ only to run the tests in `capella/tests/`.

## Attribution

Built by Austin Gonyou (Couchbase) and Jason Hunt (IntePros Federal). The agent workflows in the
full demo are built in [Celios Nomad](https://nomad.celiosai.com).

## License and use

Shared for evaluation. No open-source license is granted; contact the maintainer before
redistributing. The sample data is made up. Couchbase Lite Swift Enterprise Edition is free for
development; production use needs a Couchbase license.

## Maintainer

Austin Gonyou ([@agonyou](https://github.com/agonyou))
