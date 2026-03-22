# Pirouette

A choreography ownership protocol deployed on the Stacks blockchain. Pirouette enables dancers, directors, and dance companies to register movement sequences on-chain, manage licensing rights, schedule staging events, handle collaboration agreements, and resolve intellectual property disputes — all without intermediaries.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Contract Architecture](#contract-architecture)
  - [Constants](#constants)
  - [Data Structures](#data-structures)
- [Contract Functions](#contract-functions)
  - [Participant Management](#participant-management)
  - [Sequence Management](#sequence-management)
  - [Licensing](#licensing)
  - [Staging Events](#staging-events)
  - [Collaboration Requests](#collaboration-requests)
  - [Dispute Resolution](#dispute-resolution)
  - [Admin Functions](#admin-functions)
  - [Read-Only Functions](#read-only-functions)
- [Error Reference](#error-reference)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Fee Model](#fee-model)
- [License](#license)

---

## Overview

Pirouette provides a decentralized registry for choreographic works. Choreographers register sequences with an immutable content hash anchored to off-chain documents, set tiered licensing fees, and collect royalties automatically when licenses are acquired. Coauthors receive their share of royalties on-chain according to pre-agreed basis points. A built-in dispute system lets the platform administrator adjudicate plagiarism or rights claims without requiring external arbitration.

---

## Features

- **On-chain choreography registry** — Register movement sequences with SHA-256 content hashes that prove authorship and timestamp.
- **Tiered licensing** — Four license types (personal, studio, commercial, exclusive) each with independent pricing in micro-STX.
- **Automated royalty distribution** — Platform fees and coauthor shares are calculated and transferred atomically at license acquisition.
- **Coauthor revenue splits** — Up to five coauthors can receive a proportional share (capped at 50% combined) of all royalty income.
- **Exclusive lock mechanism** — Granting an exclusive license automatically locks the sequence against further changes or new licenses.
- **Staging event management** — Licensed performers can schedule, confirm, and record per-event royalty payments for live performances.
- **Collaboration workflow** — Any participant can propose coauthorship with a specific revenue share; the sequence owner accepts or rejects.
- **Dispute resolution** — Participants can file disputes with evidence hashes; the contract administrator resolves or dismisses them.
- **Participant roles** — Three distinct roles (dancer, director, company) allow front-end applications to tailor the user experience.
- **Configurable platform fee** — The contract owner can adjust the platform fee up to a hard cap of 10%.

---

## Contract Architecture

### Constants

| Constant | Value | Description |
|---|---|---|
| `STATUS-DRAFT` | `u0` | Sequence registered but not yet publicly discoverable |
| `STATUS-PUBLISHED` | `u1` | Sequence available for licensing |
| `STATUS-ARCHIVED` | `u2` | Sequence retired; no new licenses can be granted |
| `STATUS-DISPUTED` | `u3` | Sequence flagged pending dispute resolution |
| `LICENSE-PERSONAL` | `u0` | Non-commercial personal use |
| `LICENSE-STUDIO` | `u1` | Studio or teaching use |
| `LICENSE-COMMERCIAL` | `u2` | Commercial performance rights |
| `LICENSE-EXCLUSIVE` | `u3` | Exclusive rights transfer; locks the sequence |
| `ROLE-DANCER` | `u0` | Individual dancer |
| `ROLE-DIRECTOR` | `u1` | Choreographic director |
| `ROLE-COMPANY` | `u2` | Dance company or organization |

### Data Structures

**participants** — Stores profile information for every registered address, including display name, role, bio hash, activity status, number of sequences owned, and cumulative earnings.

**sequences** — Stores the full metadata for a choreographic work: owner, title, description, content hash, genre, duration, difficulty (1–5), lifecycle status, per-type license fees, coauthor lists with basis-point shares, aggregate revenue stats, and exclusive lock flag.

**owner-sequences** — An indexed mapping that allows enumeration of all sequences belonging to a given owner by sequential index.

**licenses** — Stores each license grant with the associated sequence, licensee, license type, grant and expiry block heights, fee paid, performance limit, performances used, territory, and active flag.

**licensee-index** — A quick-lookup map keyed by `(sequence-id, licensee)` returning the corresponding license ID. Used to prevent duplicate licenses and to gate staging event creation.

**staging-events** — Records scheduled performances linked to a specific sequence, organizer, venue, event date (block height), ticket price, performer cap, confirmation status, and royalty payment flag.

**collab-requests** — Stores collaboration proposals including the requestor, proposed revenue share in basis points, a free-text message, and status (pending / accepted / rejected).

**disputes** — Stores dispute records with complainant, respondent, reason text, evidence hash, resolution status, and timestamps.

---

## Contract Functions

### Participant Management

#### `register-participant`

```
(register-participant (display-name (string-ascii 64)) (role uint) (bio-hash (buff 32)))
```

Registers the calling principal as a platform participant. Each address may register only once. The `role` must be `u0` (dancer), `u1` (director), or `u2` (company). `bio-hash` is the SHA-256 hash of an off-chain biography or portfolio document. Returns `(ok true)` on success.

---

#### `update-participant`

```
(update-participant (display-name (string-ascii 64)) (bio-hash (buff 32)))
```

Updates the display name and bio hash for the calling participant. The account must exist and be active. Returns `(ok true)` on success.

---

#### `deactivate-account`

```
(deactivate-account)
```

Marks the calling participant's account as inactive. Deactivated accounts cannot register new sequences or acquire licenses. Returns `(ok true)` on success.

---

### Sequence Management

#### `register-sequence`

```
(register-sequence
  (title            (string-ascii 128))
  (description      (string-ascii 256))
  (content-hash     (buff 32))
  (genre            (string-ascii 32))
  (duration-secs    uint)
  (difficulty       uint)
  (fee-personal     uint)
  (fee-studio       uint)
  (fee-commercial   uint)
  (fee-exclusive    uint)
  (coauthors        (list 5 principal))
  (coauthor-shares  (list 5 uint)))
```

Registers a new choreographic sequence on-chain. `content-hash` is the SHA-256 of the authoritative off-chain choreography document. `difficulty` must be between `u1` and `u5`. `coauthors` and `coauthor-shares` must have equal lengths; the combined shares must not exceed `u5000` (50% in basis points). The caller cannot appear in the coauthor list. The sequence is created with `STATUS-DRAFT` and must be explicitly published before licenses can be acquired. Returns `(ok sequence-id)` on success.

---

#### `publish-sequence`

```
(publish-sequence (sequence-id uint))
```

Transitions a draft sequence to `STATUS-PUBLISHED`, making it discoverable and licensable. Only the sequence owner may call this function. Returns `(ok true)` on success.

---

#### `archive-sequence`

```
(archive-sequence (sequence-id uint))
```

Moves a sequence to `STATUS-ARCHIVED`, preventing new license grants. Existing licenses remain valid. Only the sequence owner may call this function. Returns `(ok true)` on success.

---

#### `update-sequence-metadata`

```
(update-sequence-metadata
  (sequence-id  uint)
  (title        (string-ascii 128))
  (description  (string-ascii 256))
  (genre        (string-ascii 32))
  (difficulty   uint))
```

Updates the descriptive metadata for a sequence. The content hash cannot be changed after the sequence is created. This function fails if the sequence is locked (i.e., an exclusive license has been granted). Only the sequence owner may call this function. Returns `(ok true)` on success.

---

#### `update-license-fees`

```
(update-license-fees
  (sequence-id     uint)
  (fee-personal    uint)
  (fee-studio      uint)
  (fee-commercial  uint)
  (fee-exclusive   uint))
```

Updates the per-type license fees for a sequence. Fees are denominated in micro-STX. This function fails if the sequence is locked. Only the sequence owner may call this function. Returns `(ok true)` on success.

---

#### `transfer-sequence`

```
(transfer-sequence (sequence-id uint) (new-owner principal))
```

Transfers ownership of a sequence to another registered and active participant. The sequence must not be locked. The new owner must already be registered on the platform. The caller cannot transfer to themselves. Returns `(ok true)` on success.

---

### Licensing

#### `acquire-license`

```
(acquire-license
  (sequence-id       uint)
  (license-type      uint)
  (expires-at        uint)
  (performance-limit uint)
  (territory         (string-ascii 64)))
```

Acquires a license for a published, unlocked sequence. The caller must be a registered participant and must not already hold a license for the sequence. `license-type` must be one of the four defined constants. `expires-at` is an absolute Stacks block height; pass `u0` for a perpetual license. `performance-limit` caps the number of recordable performances; pass `u0` for unlimited. The required fee is transferred atomically: the platform cut goes to the treasury, and the remaining royalty is distributed to the owner (and coauthors). Granting an exclusive license locks the sequence. Returns `(ok license-id)` on success.

---

#### `record-performance`

```
(record-performance (license-id uint))
```

Increments the performance counter on a license. Only the licensee may call this function. The license must be active, not expired (by block height), and must not have reached its performance limit. Returns `(ok true)` on success.

---

#### `revoke-license`

```
(revoke-license (license-id uint))
```

Deactivates an existing license and removes it from the licensee index. Only the sequence owner may revoke a license. This is intended for terms-of-use violations. Returns `(ok true)` on success.

---

### Staging Events

#### `create-staging-event`

```
(create-staging-event
  (sequence-id    uint)
  (venue          (string-ascii 128))
  (event-date     uint)
  (ticket-price   uint)
  (max-performers uint)
  (notes          (string-ascii 256)))
```

Creates a staging event record for a sequence. The caller must hold an active, non-expired license for the sequence. `event-date` must be a future block height. `ticket-price` is in micro-STX; pass `u0` for a free event. The event is created in an unconfirmed state. Returns `(ok event-id)` on success.

---

#### `confirm-staging-event`

```
(confirm-staging-event (event-id uint) (additional-royalty uint))
```

Confirms a staging event and optionally pays an additional per-event royalty to the sequence owner. Only the event organizer may call this function. If `additional-royalty` is greater than zero, the platform fee is deducted and the remainder is distributed to the sequence owner. Returns `(ok true)` on success.

---

### Collaboration Requests

#### `request-collaboration`

```
(request-collaboration
  (sequence-id        uint)
  (message            (string-ascii 256))
  (proposed-share-bp  uint))
```

Submits a request to be added as a coauthor on a sequence. The requestor must be a registered participant and cannot be the sequence owner. `proposed-share-bp` is the requested revenue share in basis points and cannot exceed `u5000` (50%). The sequence must not be locked. Returns `(ok request-id)` on success.

---

#### `accept-collaboration`

```
(accept-collaboration (request-id uint))
```

Accepts a pending collaboration request. Only the sequence owner may call this function. The addition of the proposed share must keep total coauthor shares within the 50% cap. The sequence must not be locked. Sets the request status to accepted. Returns `(ok true)` on success.

---

#### `reject-collaboration`

```
(reject-collaboration (request-id uint))
```

Rejects a pending collaboration request. Only the sequence owner may call this function. Sets the request status to rejected. Returns `(ok true)` on success.

---

### Dispute Resolution

#### `file-dispute`

```
(file-dispute
  (sequence-id    uint)
  (reason         (string-ascii 256))
  (evidence-hash  (buff 32)))
```

Files a dispute against a sequence, for example to claim plagiarism. The caller must be a registered participant and cannot be the sequence owner. Disputes cannot be filed against archived sequences. Filing a dispute automatically transitions the sequence to `STATUS-DISPUTED`, halting new license grants. `evidence-hash` is the SHA-256 of off-chain supporting documentation. Returns `(ok dispute-id)` on success.

---

#### `resolve-dispute`

```
(resolve-dispute
  (dispute-id       uint)
  (resolution       uint)
  (restore-published bool))
```

Resolves an open dispute. Only the contract owner (administrator) may call this function. `resolution` must be `u1` (resolved) or `u2` (dismissed). If `restore-published` is `true`, the sequence status is reset to `STATUS-PUBLISHED` after resolution. Returns `(ok true)` on success.

---

### Admin Functions

#### `set-platform-fee`

```
(set-platform-fee (new-fee-bp uint))
```

Updates the platform fee expressed in basis points. The fee cannot exceed `u1000` (10%). Only the contract owner may call this function. The default fee is `u250` (2.5%). Returns `(ok true)` on success.

---

#### `set-treasury`

```
(set-treasury (new-treasury principal))
```

Updates the treasury address that receives the platform fee portion of all license payments. Only the contract owner may call this function. Returns `(ok true)` on success.

---

### Read-Only Functions

| Function | Parameters | Returns |
|---|---|---|
| `get-participant` | `addr principal` | `(optional participant-tuple)` |
| `get-sequence` | `sequence-id uint` | `(optional sequence-tuple)` |
| `get-license` | `license-id uint` | `(optional license-tuple)` |
| `get-license-for-licensee` | `sequence-id uint, licensee principal` | `(optional license-tuple)` |
| `get-staging-event` | `event-id uint` | `(optional event-tuple)` |
| `get-collab-request` | `request-id uint` | `(optional request-tuple)` |
| `get-dispute` | `dispute-id uint` | `(optional dispute-tuple)` |
| `get-owner-sequence-at` | `owner principal, index uint` | `(optional {sequence-id uint})` |
| `get-sequence-nonce` | — | `uint` |
| `get-license-nonce` | — | `uint` |
| `get-event-nonce` | — | `uint` |
| `get-platform-fee-bp` | — | `uint` |
| `get-treasury` | — | `principal` |
| `is-license-valid` | `license-id uint` | `bool` |
| `quote-license-fee` | `sequence-id uint, license-type uint` | `(response uint uint)` |

`is-license-valid` returns `true` only when the license is active, has not exceeded its block-height expiry (or is perpetual), and has not exceeded its performance limit (or is unlimited).

`quote-license-fee` returns the fee in micro-STX for a given sequence and license type without executing a transaction.

---

## Error Reference

| Error | Code | Description |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller does not have permission for the requested operation |
| `ERR-NOT-FOUND` | `u101` | The referenced record does not exist |
| `ERR-ALREADY-EXISTS` | `u102` | The record already exists and cannot be created again |
| `ERR-INVALID-PARAMS` | `u103` | One or more parameters failed validation |
| `ERR-ALREADY-REGISTERED` | `u104` | The caller is already registered as a participant |
| `ERR-NOT-REGISTERED` | `u105` | The caller or referenced address is not a registered participant |
| `ERR-LICENSE-EXPIRED` | `u106` | The license is inactive, past its expiry, or performance limit reached |
| `ERR-ALREADY-LICENSED` | `u107` | The caller already holds a license for this sequence |
| `ERR-INSUFFICIENT-PAYMENT` | `u108` | The provided payment does not meet the required fee |
| `ERR-TRANSFER-FAILED` | `u109` | An STX transfer failed during execution |
| `ERR-SEQUENCE-LOCKED` | `u110` | The sequence is locked due to an exclusive license and cannot be modified |
| `ERR-INVALID-STATUS` | `u111` | The record is not in the expected status for the requested operation |
| `ERR-SELF-OPERATION` | `u112` | The operation is not permitted between the same principal (e.g., licensing your own work) |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for test scripts)
- A Stacks wallet and the [Stacks CLI](https://github.com/hirosystems/stacks.js) for mainnet or testnet deployment

### Clone the Repository

```bash
git clone https://github.com/your-org/pirouette.git
cd pirouette
```

### Initialize the Clarinet Project

If the project was not already initialized with Clarinet:

```bash
clarinet new pirouette
cd pirouette
```

Copy `pirouette.clar` into the `contracts/` directory and add the contract to `Clarinet.toml`:

```toml
[contracts.pirouette]
path = "contracts/pirouette.clar"
clarity_version = 3
epoch = "3.0"
```

### Verify the Contract

```bash
clarinet check
```

A successful check produces no errors and confirms the contract syntax and types are valid.

---

## Running Tests

Clarinet supports unit tests written in TypeScript using Vitest. Place test files in the `tests/` directory.

```bash
clarinet test
```

To run a specific test file:

```bash
clarinet test tests/pirouette.test.ts
```

To open the Clarinet interactive console for manual exploration:

```bash
clarinet console
```

Example console session:

```clarity
;; Register a participant
(contract-call? .pirouette register-participant "Alice" u0 0x...)

;; Register a sequence
(contract-call? .pirouette register-sequence
  "Spring Sonata" "A lyrical piece for two dancers" 0x...
  "Contemporary" u180 u3
  u1000000 u5000000 u20000000 u100000000
  (list) (list))

;; Publish the sequence
(contract-call? .pirouette publish-sequence u1)

;; Quote a license fee
(contract-call? .pirouette quote-license-fee u1 u1)
```

---

## Deployment

### Testnet

1. Obtain testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Configure your deployer account in `Clarinet.toml`:

```toml
[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase goes here ..."
balance = 1000000000
```

3. Deploy using the Clarinet deploy command targeting testnet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply -p deployments/default.testnet-plan.yaml
```

4. Confirm the deployment on the [Hiro Testnet Explorer](https://explorer.hiro.so/?chain=testnet).

### Mainnet

1. Ensure the deployer wallet holds sufficient STX to cover transaction fees.

2. Generate and review the mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Inspect the generated plan file in `deployments/` and verify all contract names, epochs, and fee settings are correct.

4. Apply the deployment:

```bash
clarinet deployments apply -p deployments/default.mainnet-plan.yaml
```

5. After deployment, call `set-treasury` to configure the address that will receive platform fees if it differs from the contract deployer:

```bash
stx call set-treasury '(principal "SP...")' --contract pirouette --network mainnet
```

6. Confirm deployment and contract interactions on the [Hiro Mainnet Explorer](https://explorer.hiro.so/).

---

## Fee Model

All monetary values are denominated in micro-STX (1 STX = 1,000,000 micro-STX).

When a license is acquired, the total fee is split as follows:

```
platform_cut  = fee * platform_fee_bp / 10000
royalty       = fee - platform_cut

coauthor_total_bp  = sum of coauthor-shares
coauthor_total     = royalty * coauthor_total_bp / 10000
owner_royalty      = royalty - coauthor_total
```

The platform cut is sent directly to the treasury address. The owner royalty is transferred to the sequence owner. Coauthor distributions follow the same proportional logic applied to the coauthor share pool.

The default platform fee is 250 basis points (2.5%). The contract owner may adjust this up to a maximum of 1000 basis points (10%) using `set-platform-fee`.

Coauthor shares are capped at a combined maximum of 5000 basis points (50%), guaranteeing the primary owner retains at least half of all royalty income.

---

## License

This project is released under the MIT License. See `LICENSE` for details.