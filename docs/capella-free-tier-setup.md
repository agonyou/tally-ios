# Run Tally on your own Capella free tier

This takes you from nothing to the app on an iPhone simulator, syncing one sample store through
your own Couchbase Capella cluster. Allow about an hour, most of it waiting for Capella to
provision. It costs nothing: the free tier needs no credit card.

What you end up with:

```
iPhone / Simulator                        Capella (free tier, your account)
┌──────────────────────┐   wss://   ┌──────────────────────────────────────────┐
│ Tally                │◄──────────►│ App Services endpoint "inventorycount"   │
│ Couchbase Lite       │            │   access rules, one per collection       │
│ (works offline)      │            ├──────────────────────────────────────────┤
└──────────────────────┘            │ Cluster: bucket inventorycount           │
                                    │   scope inventory, 8 collections         │
                                    └──────────────────────────────────────────┘
```

The agent workflows (Celios Nomad) are **not** part of this setup. The sample data includes four
proposals of the kind those workflows write after a person approves them, so the app's screens
have something to show; nothing generates new ones.

## 1. What you need

| Need | Notes |
|---|---|
| A Mac with Xcode 26.x and an iOS 26 simulator | The app targets iOS 26.0. |
| Apple Intelligence turned on, on the Mac | For voice and text parsing and the written summary. Without it you can still scan, look up, sync and browse the store data. |
| `jq` and `curl` | `brew install jq`. `curl` ships with macOS. |
| A Capella account | Step 2. |

The on-device model does not answer on the iOS 26.3 simulator even when it shows *Ready* (see
Troubleshooting in [`ios/README.md`](../ios/README.md)). To try voice and text counting, use an
iPhone with Apple Intelligence.

## 2. Create a Capella account and an API key

1. Sign up at <https://cloud.couchbase.com/sign-up>. Skip the guided cluster setup if it is
   offered: the script creates the cluster.
2. In the Capella console, open your **Organization → Settings → API Keys → Generate Key**.
3. Name it, tick **Organization Owner**, leave the rest as it is, and **Generate**.
4. **Download the key.** The secret is shown once. You need the value called *API Secret* in the
   console (`APIKeyToken` in the downloaded file), not the 32-character Key ID.

Capella allows **one free-tier cluster per organization**. If your organization already has one,
the script finds it and asks before adding this app's bucket to it.

## 3. Get the code and fill in one value

```bash
git clone https://github.com/agonyou/tally-ios.git
cd tally-ios/ios
cp provision.env.example provision.env
```

Open `provision.env` and:

- paste the API secret between the quotes of `CB_API_KEY=''`;
- set `MANAGER_PASS` and `BOB_PASS` to passwords of your own (8 or more characters, with an
  upper-case letter, a lower-case letter, a number and one of `!` `@` `+`). Left blank they become
  `Password1!`, which is published in this repository.

Leave everything else. `provision.env` is in `.gitignore`; do not commit it.

## 4. Create the backend

```bash
source provision.env && ./setup-capella.sh
```

The script is safe to re-run: it skips what already exists. It:

1. creates project `MobileDevProject` and a free-tier cluster (AWS `us-east-2`), then waits for it: **5 to 25 minutes**;
2. creates bucket `inventorycount`, scope `inventory` and eight collections;
3. creates an App Service and waits for it: **15 to 25 minutes**;
4. creates the App Endpoint `inventorycount` and uploads the access rules from `capella/sync-functions/`;
5. creates the sign-ins `manager` and `bob`;
6. writes the endpoint's `wss://` address into `InventoryCount/Info.plist`.

It ends with `DONE! Backend is fully configured.` and prints the address.

Two things it does that you should know about:

- It allows connections to the App Service from any IP address (`0.0.0.0/0`), so a phone on any
  network can sync. Sign-in is still required. Narrow it in **App Services → Allowed IP
  Addresses** if you prefer.
- It saves a generated admin password and the ids of what it created into `provision.env`.

## 5. Load the sample store

```bash
source provision.env && ./seed-store-data.sh
```

Run `source provision.env` again as shown: the setup script wrote new values into the file after
your shell had read it.

This loads one made-up store, `store-001`: 11 products, their stock records, 10 bays, 2 trucks,
1 delivery and 4 sample proposals. It also gives `bob` access to the store's shared data and
creates a driver, `marcus`, for truck TRK-101 (same password as `bob` unless you set `MARCUS_PASS`
in `provision.env`). The data is in [`capella/seed/store-001.json`](../capella/seed/store-001.json).

Delivery times and alert dates are relative to the moment you load them. **Re-run the same command
on a later day to make them current.** Add `--dry-run` to see what it would write, or
`--no-proposals` to leave the sample proposals out.

## 6. Run the app

1. `open InventoryCount.xcodeproj`, then **File → Packages → Resolve Package Versions**.
2. Pick an iPhone simulator on iOS 26 and press **Cmd+R**. No signing is needed for the simulator.
3. In the app, open **Model & sync**. Under cloud sync, sign in as `bob` with the password you
   set, and set **Crew / Team** to **`store-001`**.
4. Wait for the sync state to read *Up to date*.

## 7. See it work

| Try | Expect |
|---|---|
| Store snapshot (storefront button on the capture screen) | 11 SKUs; 3 out of stock, 4 low. |
| Look up a product: type `milk` | Imported Milk, 31 on hand, Aisle 4 · Shelf 1 · Bin 4. |
| Look up: type `my dog is hungry` | The dog food, found by meaning, on the device. |
| Deliveries and trucks | SHP-OUT-8003 due in about three hours; TRK-101 running 39 °F against a 34 °F set point. |
| Scan a product, on a real iPhone | The barcodes in [`docs/demo-props/`](./demo-props) match four of the sample products. |
| Count something, then open the cluster in Capella: **Data Tools → Documents**, `inventorycount` › `inventory` › `counts` | Your count, as a document whose id starts `count::`, next to the stock records. |
| Turn the Mac's Wi-Fi off, count two items, turn it on | The counts save at once and sync when the connection returns. |
| Sign out, sign in as `marcus`, crew `truck-TRK-101` | Only his truck and its delivery: the access rules decide what each person's device receives. |
| Two simulators, peer-to-peer on in **Model & sync** | Counts move between them with no cloud at all. |

To change what the store system "says", edit a stock record in the Capella document editor: the
phone shows the new number within a few seconds.

## 8. How access works

Each collection has one access rule in `capella/sync-functions/`. A rule decides who may write a
document and which channels it goes to; a person's device receives only the channels they hold.

| Document | Channel | Who receives it |
|---|---|---|
| A phone count | its team, such as `store-001` | that store's crew |
| A stock record | its `store_id` | that store's crew |
| A product, a bay, a truck | `stores` | every store crew, not drivers |
| A truck | also `truck-<id>` | that truck's driver |
| A delivery | the destination store, and the truck's driver | |
| Everything | `admin` | the manager |

The rules have tests: `node --test capella/tests/*.test.mjs` (Node 20 or later). They include a
check that every sample document is accepted and reaches the right people.

## 9. Keeping it, pausing it, removing it

- A free-tier cluster **turns itself off after 72 hours without activity**. Run
  `source provision.env && ./setup-capella.sh` again to turn it back on; nothing is lost.
- To remove everything the script created: `source provision.env && ./teardown-capella.sh`. It
  deletes only what it created itself and leaves anything it found already there.
- To reset the phone's local data, delete the app from the simulator.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `API error … HTTP 401` at step 1 of the script | `CB_API_KEY` holds the Key ID or is empty. Paste the API **Secret**, then `source provision.env` again. |
| `HTTP 403` on `/organizations` | The key is not Organization Owner. Make a new key, or set `CB_ORGANIZATION_ID` and `CB_PROJECT_ID` in `provision.env` for a Project Owner key. |
| `HTTP 422` creating the cluster | The organization already has its one free-tier cluster. Re-run and answer `y` to use it. |
| The script stops while waiting | It waits up to 30 minutes per step. Re-run it; it carries on where it stopped. |
| `seed-store-data.sh` says `APPSVC_ADMIN_PASS is empty` | Run `source provision.env` again first. |
| `seed-store-data.sh` reports `HTTP 403` on a document | The access rule refused it; the message names the reason. Re-run `setup-capella.sh` to upload the current rules. |
| The app says cloud sync is *Not provisioned* | `Info.plist` still has `wss://PLACEHOLDER`. Run `tools/point-at-endpoint.sh <your wss address>`, then rebuild. |
| Sign-in fails with 401 | Wrong password for `bob`. Set `BOB_PASS` in `provision.env` and re-run `setup-capella.sh`. |
| Signed in, but the Store snapshot is empty | The crew is not `store-001`, or step 5 was skipped. |
| The app cannot connect after a few days | The cluster turned itself off. See section 9. |
