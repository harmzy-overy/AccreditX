# AccreditX

AccreditX is a Clarity smart contract deployed on the Stacks blockchain that governs academic program accreditation workflows entirely on-chain. It coordinates the full accreditation lifecycle — from institutional registration and program submission through panel review, milestone tracking, renewal, and appeals — providing a transparent and tamper-resistant record of every decision.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Status Codes](#status-codes)
  - [Milestone Status Codes](#milestone-status-codes)
  - [Vote Types](#vote-types)
  - [Accreditation Tiers](#accreditation-tiers)
  - [Panel Configuration](#panel-configuration)
  - [Fee Structure](#fee-structure)
- [Contract Functions](#contract-functions)
  - [Admin Functions](#admin-functions)
  - [Accreditor Management](#accreditor-management)
  - [Institution Management](#institution-management)
  - [Panel Management](#panel-management)
  - [Program Submission](#program-submission)
  - [Review Workflow](#review-workflow)
  - [Milestone Management](#milestone-management)
  - [Accreditation Lifecycle](#accreditation-lifecycle)
  - [Appeal Process](#appeal-process)
  - [Read-Only Queries](#read-only-queries)
- [Error Codes](#error-codes)
- [Data Maps Reference](#data-maps-reference)
- [Installation](#installation)
- [Deployment](#deployment)
- [Usage Walkthrough](#usage-walkthrough)
- [Security Considerations](#security-considerations)

---

## Overview

AccreditX replaces opaque, paper-based accreditation processes with a fully auditable on-chain governance model. Institutions register on-chain, submit programs with a SHA-256 document hash anchoring off-chain materials, and then receive a structured review from a panel of registered accreditors. The panel votes within a defined block window, and upon finalization the program receives an accreditation tier and expiry block. Milestones can be added post-approval to enforce ongoing compliance. Rejected programs may file a single active appeal. The entire state of every program, panel, vote, milestone, and appeal is queryable at any block height.

---

## Features

- **Institutional registration** — Any Stacks principal may register as an institution and submit academic programs for review.
- **Permissioned accreditor registry** — Admins maintain a curated list of accreditors who are eligible to sit on review panels.
- **Configurable review panels** — Panels of 3 to 9 accreditors are assembled per discipline; each panel has a designated chair.
- **Multi-round review sessions** — A panel can open successive review rounds for a program, each with a configurable voting window measured in Stacks blocks.
- **Quorum-enforced voting** — Each review requires a simple majority quorum (floor(n/2) + 1) before a result can be finalized.
- **Three-tier accreditation** — Approved programs receive Provisional (~1 year), Standard (~2 year), or Excellence (~3 year) accreditation.
- **Milestone tracking** — Admins add time-bound compliance milestones to approved programs; institutions submit evidence and panel members verify outcomes.
- **Accreditation lifecycle management** — Approved programs can be suspended, reinstated, revoked, or renewed with a fresh review cycle.
- **Structured appeal process** — Rejected institutions may file a single documented appeal; admins resolve appeals and can return a program to the submission queue.
- **Configurable fee model** — Review and accreditation fees are adjustable by admins and collected into a configurable treasury address.
- **Protocol pause switch** — Admins can pause most write operations for emergency maintenance; only the contract owner can unpause.
- **Comprehensive read-only surface** — All data maps are individually queryable; a protocol stats endpoint returns aggregate counters and configuration.

---

## Architecture

The contract is organized around seven primary data maps: `institutions`, `programs`, `panels`, `panel-members`, `reviews`, `milestones`, and `appeals`. Supporting maps (`review-votes`, `program-review-round`, `program-milestone-count`, `program-appeal`, `accreditors`, `admins`) track auxiliary state.

Access control is layered:

| Role | Who | Capabilities |
|---|---|---|
| Contract Owner | Deploying principal (immutable) | All admin actions plus unpause, treasury change, owner-only removals |
| Admin | Principals added via `add-admin` | Accreditor/institution management, panel creation, program assignment, fee changes, milestone administration, appeals resolution, pause |
| Panel Chair | Accreditor designated as chair | Open review sessions, add/remove panel members, transfer chair |
| Panel Member | Active accreditor on the panel | Cast review votes, verify milestones |
| Institution | Registered and active institution | Submit programs, update draft documents, submit milestone evidence, initiate renewals, file appeals |

### Status Codes

| Constant | Value | Meaning |
|---|---|---|
| `STATUS-DRAFT` | 0 | Program created but not yet submitted |
| `STATUS-SUBMITTED` | 1 | Submitted and awaiting panel assignment |
| `STATUS-IN-REVIEW` | 2 | Assigned to a panel; review session open or pending |
| `STATUS-APPROVED` | 3 | Accreditation granted |
| `STATUS-REJECTED` | 4 | Review finalized with rejection |
| `STATUS-SUSPENDED` | 5 | Accreditation temporarily suspended by admin |
| `STATUS-REVOKED` | 6 | Accreditation permanently revoked |

### Milestone Status Codes

| Constant | Value | Meaning |
|---|---|---|
| `MILESTONE-PENDING` | 0 | Awaiting evidence or verification |
| `MILESTONE-ACHIEVED` | 1 | Verified as met by a panel member or admin |
| `MILESTONE-MISSED` | 2 | Marked as missed (past due or failed verification) |
| `MILESTONE-WAIVED` | 3 | Waived by an admin |

### Vote Types

| Constant | Value |
|---|---|
| `VOTE-APPROVE` | 1 |
| `VOTE-REJECT` | 2 |
| `VOTE-ABSTAIN` | 3 |

### Accreditation Tiers

| Constant | Value | Approximate Duration |
|---|---|---|
| `TIER-PROVISIONAL` | 1 | ~1 year (52,560 blocks) |
| `TIER-STANDARD` | 2 | ~2 years (105,120 blocks) |
| `TIER-EXCELLENCE` | 3 | ~3 years (157,680 blocks) |

Block estimates assume ~10 minutes per Stacks block.

### Panel Configuration

| Parameter | Value |
|---|---|
| Minimum panel size | 3 members |
| Maximum panel size | 9 members |
| Default review window | 1,440 blocks (~10 days) |
| Renewal review window | 720 blocks (~5 days) |

### Fee Structure

| Fee | Default | Unit |
|---|---|---|
| Review / submission fee | 1,000,000 | microSTX (1 STX) |
| Accreditation approval fee | 5,000,000 | microSTX (5 STX) |

Both fees are configurable by admins. Fees are transferred to the `treasury` principal at the time of the triggering transaction.

---

## Contract Functions

### Admin Functions

---

#### `add-admin`

```clarity
(add-admin (new-admin principal))
```

Grants admin privileges to the specified principal. Only the contract owner may call this function. Returns `(ok true)` on success or `ERR-ALREADY-EXISTS` if the principal is already an admin.

| Parameter | Type | Description |
|---|---|---|
| `new-admin` | `principal` | The principal to promote to admin |

---

#### `remove-admin`

```clarity
(remove-admin (admin principal))
```

Revokes admin privileges from the specified principal. Only the contract owner may call this function. The contract owner cannot be removed. Returns `(ok true)` on success.

| Parameter | Type | Description |
|---|---|---|
| `admin` | `principal` | The admin principal to deactivate |

---

#### `set-review-fee`

```clarity
(set-review-fee (new-fee uint))
```

Updates the STX fee (in microSTX) charged when an institution submits a program or initiates a renewal. Must be greater than zero. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `new-fee` | `uint` | New fee amount in microSTX |

---

#### `set-accreditation-fee`

```clarity
(set-accreditation-fee (new-fee uint))
```

Updates the STX fee (in microSTX) charged to an institution when their program is approved. Must be greater than zero. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `new-fee` | `uint` | New fee amount in microSTX |

---

#### `set-treasury`

```clarity
(set-treasury (new-treasury principal))
```

Changes the principal that receives all collected fees. Only the contract owner may call this function.

| Parameter | Type | Description |
|---|---|---|
| `new-treasury` | `principal` | The new treasury recipient |

---

#### `pause-protocol`

```clarity
(pause-protocol)
```

Halts most write operations across the protocol. Requires admin privileges. While paused, program submissions, voting, milestone actions, renewals, and appeals cannot be executed.

---

#### `unpause-protocol`

```clarity
(unpause-protocol)
```

Resumes normal protocol operation. Only the contract owner may call this function.

---

### Accreditor Management

---

#### `register-accreditor`

```clarity
(register-accreditor (accreditor principal) (name (string-ascii 64)) (expertise (string-ascii 64)))
```

Registers a new accreditor in the registry, making them eligible to be added to review panels. Requires admin privileges. Returns `(ok true)` on success.

| Parameter | Type | Description |
|---|---|---|
| `accreditor` | `principal` | The accreditor's Stacks address |
| `name` | `string-ascii 64` | Display name |
| `expertise` | `string-ascii 64` | Discipline or area of expertise |

---

#### `deactivate-accreditor`

```clarity
(deactivate-accreditor (accreditor principal))
```

Marks an accreditor as inactive, preventing them from being added to future panels. Requires admin privileges. Does not remove existing panel memberships.

| Parameter | Type | Description |
|---|---|---|
| `accreditor` | `principal` | The accreditor to deactivate |

---

### Institution Management

---

#### `register-institution`

```clarity
(register-institution (name (string-ascii 128)))
```

Self-registers the calling principal as an institution. Institutions are required before any program submission. Each principal may only register once.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 128` | The institution's official name |

---

#### `deactivate-institution`

```clarity
(deactivate-institution (institution principal))
```

Marks an institution as inactive, preventing further program submissions. Requires admin privileges. Existing programs are unaffected.

| Parameter | Type | Description |
|---|---|---|
| `institution` | `principal` | The institution to deactivate |

---

### Panel Management

---

#### `create-panel`

```clarity
(create-panel (name (string-ascii 64)) (discipline (string-ascii 64)) (chair principal))
```

Creates a new review panel and designates its chair. The chair must be a registered, active accreditor. The chair is automatically added as the first panel member. Returns `(ok panel-id)` where `panel-id` is the auto-incremented identifier. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Panel display name |
| `discipline` | `string-ascii 64` | Academic discipline the panel covers |
| `chair` | `principal` | Accreditor designated as panel chair |

---

#### `add-panel-member`

```clarity
(add-panel-member (panel-id uint) (member principal))
```

Adds an active accreditor to the specified panel. The panel must be active and below the maximum size of 9. The member must not already be on the panel. Callable by admins or the panel chair.

| Parameter | Type | Description |
|---|---|---|
| `panel-id` | `uint` | Target panel identifier |
| `member` | `principal` | Accreditor to add |

---

#### `remove-panel-member`

```clarity
(remove-panel-member (panel-id uint) (member principal))
```

Deactivates a member's panel membership. The panel chair cannot be removed via this function; use `transfer-panel-chair` first. Callable by admins or the panel chair.

| Parameter | Type | Description |
|---|---|---|
| `panel-id` | `uint` | Target panel identifier |
| `member` | `principal` | Panel member to remove |

---

#### `transfer-panel-chair`

```clarity
(transfer-panel-chair (panel-id uint) (new-chair principal))
```

Transfers panel chair status to another active member of the same panel. The new chair must already be a panel member. Callable by admins or the current chair.

| Parameter | Type | Description |
|---|---|---|
| `panel-id` | `uint` | Target panel identifier |
| `new-chair` | `principal` | Existing panel member to designate as chair |

---

### Program Submission

---

#### `submit-program`

```clarity
(submit-program (name (string-ascii 128)) (discipline (string-ascii 64)) (level (string-ascii 32)) (description-hash (buff 32)))
```

Submits a new academic program for accreditation review. Transfers the current review fee to the treasury. The `description-hash` should be the SHA-256 hash of the off-chain program document. Returns `(ok program-id)` with the new program's identifier. Caller must be a registered, active institution.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 128` | Program name |
| `discipline` | `string-ascii 64` | Academic discipline |
| `level` | `string-ascii 32` | Degree level (e.g., `undergraduate`, `graduate`, `doctoral`) |
| `description-hash` | `buff 32` | SHA-256 hash of the off-chain program document |

---

#### `update-program-document`

```clarity
(update-program-document (program-id uint) (new-hash (buff 32)))
```

Updates the off-chain document hash for a program that is still in `STATUS-DRAFT`. Only callable by the institution that submitted the program. Once a program is submitted (status advances beyond draft), this function is blocked.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | Program to update |
| `new-hash` | `buff 32` | Replacement SHA-256 document hash |

---

### Review Workflow

---

#### `assign-panel-to-program`

```clarity
(assign-panel-to-program (program-id uint) (panel-id uint))
```

Assigns an active panel to a submitted program and advances the program status to `STATUS-IN-REVIEW`. The panel must have at least the minimum of 3 members. Only programs in `STATUS-SUBMITTED` may be assigned. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | Program in `STATUS-SUBMITTED` |
| `panel-id` | `uint` | Active panel with >= 3 members |

---

#### `open-review-session`

```clarity
(open-review-session (program-id uint) (review-blocks uint))
```

Opens a new voting round for a program currently in `STATUS-IN-REVIEW`. Computes the required quorum based on current panel size. If `review-blocks` is 0, the default window of 1,440 blocks is used. No new session can be opened while a prior session is unfinalized. Returns `(ok round-number)`. Callable by admins or the panel chair.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | Program under review |
| `review-blocks` | `uint` | Voting window in blocks; pass `u0` for the default (1,440 blocks) |

---

#### `cast-review-vote`

```clarity
(cast-review-vote (program-id uint) (vote uint) (rationale (string-ascii 256)))
```

Records a vote from the calling panel member for the current open review session. Valid vote values are `u1` (approve), `u2` (reject), or `u3` (abstain). Each reviewer may vote exactly once per round. The calling principal cannot be the submitting institution. Returns `(ok true)` on success.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | Program under review |
| `vote` | `uint` | `u1` approve, `u2` reject, `u3` abstain |
| `rationale` | `string-ascii 256` | Reasoning for the vote (stored on-chain) |

---

#### `finalize-review`

```clarity
(finalize-review (program-id uint) (accreditation-tier uint))
```

Closes and finalizes the current review round after the voting window has elapsed. Checks that total votes meet quorum. Approves if approve votes exceed reject votes; otherwise rejects. On approval, assigns the specified tier, calculates expiry, updates program status to `STATUS-APPROVED`, and collects the accreditation fee from the institution. On rejection, advances status to `STATUS-REJECTED`. Callable by admins or the panel chair.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | Program to finalize |
| `accreditation-tier` | `uint` | `u1` provisional, `u2` standard, `u3` excellence (applied only on approval) |

---

### Milestone Management

---

#### `add-milestone`

```clarity
(add-milestone (program-id uint) (title (string-ascii 128)) (description-hash (buff 32)) (due-block uint))
```

Adds a compliance milestone to an approved program. The due block must be in the future. Returns `(ok milestone-id)`. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | An approved program |
| `title` | `string-ascii 128` | Short milestone title |
| `description-hash` | `buff 32` | SHA-256 hash of the off-chain milestone specification |
| `due-block` | `uint` | Block height by which the milestone must be achieved |

---

#### `submit-milestone-evidence`

```clarity
(submit-milestone-evidence (milestone-id uint) (evidence-hash (buff 32)))
```

Allows the institution to attach a SHA-256 hash of supporting evidence for a pending milestone. The program must still be in `STATUS-APPROVED`. Only the institution that owns the program may call this function.

| Parameter | Type | Description |
|---|---|---|
| `milestone-id` | `uint` | Target milestone in `MILESTONE-PENDING` |
| `evidence-hash` | `buff 32` | SHA-256 hash of the submitted evidence document |

---

#### `verify-milestone`

```clarity
(verify-milestone (milestone-id uint) (achieved bool))
```

Verifies a milestone after evidence has been submitted. Passing `true` marks the milestone `MILESTONE-ACHIEVED`; `false` marks it `MILESTONE-MISSED`. Evidence must be present before verification can proceed. Callable by admins or any active member of the program's assigned panel.

| Parameter | Type | Description |
|---|---|---|
| `milestone-id` | `uint` | Target milestone with evidence submitted |
| `achieved` | `bool` | `true` to mark achieved, `false` to mark missed |

---

#### `waive-milestone`

```clarity
(waive-milestone (milestone-id uint))
```

Marks a pending milestone as `MILESTONE-WAIVED` without requiring evidence. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `milestone-id` | `uint` | Target pending milestone |

---

#### `mark-milestone-missed`

```clarity
(mark-milestone-missed (milestone-id uint))
```

Forcibly marks a pending milestone as `MILESTONE-MISSED`. The current block height must be past the milestone's `due-block`. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `milestone-id` | `uint` | Overdue pending milestone |

---

### Accreditation Lifecycle

---

#### `suspend-program`

```clarity
(suspend-program (program-id uint))
```

Suspends an approved program's accreditation, changing its status to `STATUS-SUSPENDED`. The institution retains its record but the accreditation is no longer active. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | An `STATUS-APPROVED` program |

---

#### `reinstate-program`

```clarity
(reinstate-program (program-id uint))
```

Returns a suspended program to `STATUS-APPROVED` provided the accreditation has not yet expired. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | A `STATUS-SUSPENDED` program with a future expiry block |

---

#### `revoke-accreditation`

```clarity
(revoke-accreditation (program-id uint))
```

Permanently revokes accreditation for an approved or suspended program. Sets status to `STATUS-REVOKED`, which is a terminal state with no automatic path back. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | An approved or suspended program |

---

#### `initiate-renewal`

```clarity
(initiate-renewal (program-id uint))
```

Initiates a renewal cycle for an approved, non-expired program. Transfers the review fee to the treasury, increments the renewal counter, and returns the program to `STATUS-IN-REVIEW` for a fresh panel review. Only callable by the institution that owns the program.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | An approved, non-expired program owned by the caller |

---

### Appeal Process

---

#### `file-appeal`

```clarity
(file-appeal (program-id uint) (grounds (string-ascii 512)))
```

Files a formal appeal against a rejection decision. Only one active appeal may exist per program at a time. Only the institution that owns the program may file. Returns `(ok appeal-id)`.

| Parameter | Type | Description |
|---|---|---|
| `program-id` | `uint` | A `STATUS-REJECTED` program owned by the caller |
| `grounds` | `string-ascii 512` | Written grounds for the appeal |

---

#### `resolve-appeal`

```clarity
(resolve-appeal (appeal-id uint) (upheld bool))
```

Resolves an active appeal. If upheld, the program status is reset to `STATUS-SUBMITTED` for a fresh review cycle. If dismissed, the status remains `STATUS-REJECTED`. Clears the per-program appeal lock in either case. Requires admin privileges.

| Parameter | Type | Description |
|---|---|---|
| `appeal-id` | `uint` | The appeal to resolve |
| `upheld` | `bool` | `true` to uphold (re-opens review path), `false` to dismiss |

---

### Read-Only Queries

All read-only functions are free to call and do not require any particular role.

---

#### `get-program`

```clarity
(get-program (program-id uint))
```

Returns the full program record or `none` if not found.

---

#### `get-panel`

```clarity
(get-panel (panel-id uint))
```

Returns the full panel record or `none` if not found.

---

#### `get-panel-member`

```clarity
(get-panel-member (panel-id uint) (member principal))
```

Returns the membership record for a specific principal on a panel, or `none`.

---

#### `get-review`

```clarity
(get-review (program-id uint) (round uint))
```

Returns the review record for a specific program and round number, or `none`.

---

#### `get-current-review`

```clarity
(get-current-review (program-id uint))
```

Returns the review record for the latest (current) round of the specified program.

---

#### `get-vote`

```clarity
(get-vote (program-id uint) (round uint) (reviewer principal))
```

Returns the vote record for a specific reviewer in a specific round, or `none`.

---

#### `get-milestone`

```clarity
(get-milestone (milestone-id uint))
```

Returns the full milestone record or `none` if not found.

---

#### `get-accreditor`

```clarity
(get-accreditor (accreditor principal))
```

Returns the accreditor registry entry for the specified principal, or `none`.

---

#### `get-institution`

```clarity
(get-institution (institution principal))
```

Returns the institution record for the specified principal, or `none`.

---

#### `get-appeal`

```clarity
(get-appeal (appeal-id uint))
```

Returns the full appeal record or `none` if not found.

---

#### `get-program-appeal`

```clarity
(get-program-appeal (program-id uint))
```

Returns the active appeal ID for a program, or `none` if no active appeal exists.

---

#### `is-accreditation-valid`

```clarity
(is-accreditation-valid (program-id uint))
```

Returns `true` if and only if the program is in `STATUS-APPROVED` and its expiry block is strictly greater than the current block height. Returns `false` otherwise.

---

#### `get-program-milestone-count`

```clarity
(get-program-milestone-count (program-id uint))
```

Returns the total number of milestones associated with the specified program.

---

#### `get-review-round-number`

```clarity
(get-review-round-number (program-id uint))
```

Returns the current review round number for the specified program. Returns `u0` if no review has been opened.

---

#### `get-protocol-stats`

```clarity
(get-protocol-stats)
```

Returns a tuple with aggregate protocol state:

| Field | Type | Description |
|---|---|---|
| `total-programs` | `uint` | Total programs ever submitted |
| `total-panels` | `uint` | Total panels ever created |
| `total-milestones` | `uint` | Total milestones ever added |
| `total-appeals` | `uint` | Total appeals ever filed |
| `review-fee` | `uint` | Current review fee in microSTX |
| `accreditation-fee` | `uint` | Current accreditation fee in microSTX |
| `paused` | `bool` | Whether the protocol is currently paused |
| `treasury` | `principal` | Current treasury recipient |

---

## Error Codes

| Constant | Code | Trigger Condition |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | u100 | Caller lacks required role or permission |
| `ERR-NOT-FOUND` | u101 | Referenced record does not exist |
| `ERR-ALREADY-EXISTS` | u102 | Attempted to create a record that already exists |
| `ERR-INVALID-STATUS` | u103 | Operation not permitted for the current status |
| `ERR-INVALID-PARAMS` | u104 | One or more parameters are out of range or logically invalid |
| `ERR-ALREADY-VOTED` | u105 | Reviewer has already cast a vote in this round |
| `ERR-PANEL-FULL` | u106 | Panel has reached the maximum size of 9, or is below the minimum of 3 |
| `ERR-QUORUM-NOT-MET` | u107 | Total votes in a review do not meet the required quorum |
| `ERR-MILESTONE-LOCKED` | u108 | Milestone is not in `MILESTONE-PENDING` and cannot be updated |
| `ERR-REVIEW-PERIOD-ACTIVE` | u109 | An unfinalized review session is still open |
| `ERR-REVIEW-PERIOD-EXPIRED` | u110 | The voting window for the current session has closed |
| `ERR-NOT-PANEL-MEMBER` | u111 | Caller is not an active member of the relevant panel |
| `ERR-PROGRAM-NOT-ACTIVE` | u112 | Program is not in `STATUS-APPROVED` |
| `ERR-ALREADY-PANELIST` | u113 | Principal is already a member of the panel |
| `ERR-SELF-VOTE` | u114 | The submitting institution attempted to cast a review vote |

---

## Data Maps Reference

| Map | Key | Description |
|---|---|---|
| `institutions` | `institution-id` (principal) | Registered institution records |
| `programs` | `program-id` (uint) | Academic program records |
| `panels` | `panel-id` (uint) | Review panel records |
| `panel-members` | `panel-id` + `member` | Per-panel membership and vote counts |
| `reviews` | `program-id` + `review-round` | Review session records with vote tallies |
| `review-votes` | `program-id` + `review-round` + `reviewer` | Individual vote records per reviewer per round |
| `program-review-round` | `program-id` | Current review round number per program |
| `milestones` | `milestone-id` (uint) | Compliance milestone records |
| `program-milestone-count` | `program-id` | Milestone count per program |
| `accreditors` | `accreditor` (principal) | Accreditor registry |
| `appeals` | `appeal-id` (uint) | Appeal records |
| `program-appeal` | `program-id` | Active appeal ID per program (cleared on resolution) |
| `admins` | `admin` (principal) | Admin role assignments |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- [Node.js](https://nodejs.org/) v18 or later (for test scripts, optional)
- [Stacks CLI](https://github.com/hirosystems/stacks.js) (for mainnet/testnet deployment)

### Install Clarinet

**macOS (Homebrew):**

```bash
brew install clarinet
```

**Linux / macOS (direct binary):**

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

**Windows:**

Download the latest release from the [Clarinet releases page](https://github.com/hirosystems/clarinet/releases) and add the binary to your PATH.

Verify the installation:

```bash
clarinet --version
```

### Clone and Set Up the Project

```bash
git clone https://github.com/your-org/accreditx.git
cd accreditx
```

The expected project layout:

```
accreditx/
  Clarinet.toml
  contracts/
    accreditx.clar
  tests/
    accreditx_test.ts
  settings/
    Devnet.toml
    Testnet.toml
    Mainnet.toml
```

Ensure `Clarinet.toml` declares the contract:

```toml
[contracts.accreditx]
path = "contracts/accreditx.clar"
```

### Check the Contract

```bash
clarinet check
```

This runs static analysis and type checking on all contracts in the project. All checks must pass before deployment.

### Run Tests

```bash
clarinet test
```

To run a specific test file:

```bash
clarinet test tests/accreditx_test.ts
```

---

## Deployment

### Local Devnet

Start a local Stacks devnet for iterative development:

```bash
clarinet devnet start
```

The devnet provides pre-funded wallets defined in `settings/Devnet.toml`. The contract is automatically deployed to the first wallet (`deployer`) on startup.

Open the Clarinet console to interact with the contract directly:

```bash
clarinet console
```

Example console session:

```clarity
;; Register an institution
(contract-call? .accreditx register-institution "State University")

;; Register an accreditor
(contract-call? .accreditx register-accreditor 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM "Dr. Jane Smith" "Computer Science")

;; Create a panel
(contract-call? .accreditx create-panel "CS Review Panel" "Computer Science" 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)

;; Submit a program
(contract-call? .accreditx submit-program "B.Sc. Computer Science" "Computer Science" "undergraduate" 0x0102030405060708091011121314151617181920212223242526272829303132)
```

### Testnet Deployment

1. Configure your testnet deployer account in `settings/Testnet.toml` with a funded STX address.

2. Deploy via Clarinet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

3. Confirm the deployed contract address in the Hiro Explorer at `https://explorer.hiro.so/?chain=testnet`.

### Mainnet Deployment

1. Ensure you have a funded STX address for the deployer.

2. Review all fee constants and panel configuration values in the contract before deployment. Once deployed, constants cannot be changed; only fee amounts and the treasury address are mutable.

3. Generate the mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

4. Review the generated plan in `deployments/` before proceeding.

5. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

6. After deployment, perform the following setup transactions as the contract owner:

```clarity
;; Add at least one admin
(contract-call? .accreditx add-admin 'SP_ADMIN_ADDRESS)

;; Optionally update the treasury address
(contract-call? .accreditx set-treasury 'SP_TREASURY_ADDRESS)

;; Register accreditors before creating panels
(contract-call? .accreditx register-accreditor 'SP_ACCREDITOR_1 "Name" "Discipline")
```

---

## Usage Walkthrough

The following describes the end-to-end accreditation flow in sequential order.

**1. Admin setup**

The contract owner adds one or more admins, sets the treasury address, and registers accreditors.

**2. Institution registration**

An institution self-registers by calling `register-institution`. This is a one-time action per principal.

**3. Panel creation**

An admin creates a review panel with `create-panel`, designating a chair. The chair and additional accreditors are added with `add-panel-member` until the panel has at least 3 members.

**4. Program submission**

The institution calls `submit-program` with program metadata and a SHA-256 hash of the off-chain program document. The review fee is deducted automatically. The returned `program-id` is used for all subsequent calls.

**5. Panel assignment**

An admin calls `assign-panel-to-program`, linking the program to a panel and advancing the status to `STATUS-IN-REVIEW`.

**6. Review session**

The panel chair (or an admin) calls `open-review-session` to start the voting window. Each panel member calls `cast-review-vote` with their vote and written rationale before the session closes.

**7. Finalization**

After the voting window closes, the chair or an admin calls `finalize-review` specifying the intended accreditation tier. If quorum is met and approve votes exceed reject votes, the program is approved and the accreditation fee is collected. Otherwise the program is rejected.

**8. Milestone tracking**

For approved programs, an admin adds compliance milestones with `add-milestone`. The institution submits supporting evidence using `submit-milestone-evidence`. A panel member or admin then calls `verify-milestone` to mark it achieved or missed.

**9. Renewal**

Before expiry, the institution calls `initiate-renewal` to begin a fresh review cycle, paying the review fee again.

**10. Appeal**

If a program is rejected, the institution may call `file-appeal` with documented grounds. An admin resolves the appeal with `resolve-appeal`; if upheld, the program is returned to `STATUS-SUBMITTED`.

---

## Security Considerations

- **Immutable owner** — `CONTRACT-OWNER` is set to `tx-sender` at deploy time and cannot be changed. Deploy from a secure, non-custodial address with a hardware wallet if possible.
- **Off-chain document integrity** — The contract stores SHA-256 hashes, not documents. Ensure off-chain document storage is reliable and the hash is computed correctly before submission.
- **Fee STX balance** — Institutions must hold sufficient STX to cover both the review fee at submission and the accreditation fee at approval. Insufficient balances will cause `stx-transfer?` to fail and roll back the entire transaction.
- **Quorum with small panels** — A 3-member panel requires only 2 votes for quorum. Consider requiring larger panels for high-stakes programs.
- **Expired accreditation** — `is-accreditation-valid` is the canonical check for live accreditation status. External integrations should always call this function rather than relying on the raw `status` field alone.
- **Appeal lock** — Only one appeal may be active per program at any time. This prevents spam appeals but means institutions must wait for resolution before re-appealing.
- **Protocol pause** — The pause covers most write operations but does not block read-only queries. Admins can pause the protocol in response to discovered vulnerabilities, but only the contract owner can resume it.
- **No upgradeability** — The contract has no upgrade mechanism. Bugs in deployed code require a new contract deployment and data migration. Thorough testing on devnet and testnet before mainnet deployment is critical.