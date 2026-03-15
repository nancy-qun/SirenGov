# SirenGov

Time-critical governance for the Stacks blockchain. SirenGov powers urgent community decisions, incident-response triage, and emergency mandates through short voting windows, escalating quorum tiers, and a guardian-controlled veto mechanism.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Urgency Tiers](#urgency-tiers)
  - [Proposal Lifecycle](#proposal-lifecycle)
  - [Guardian Veto](#guardian-veto)
  - [Emergency Mandate](#emergency-mandate)
- [Contract Reference](#contract-reference)
  - [Read-Only Functions](#read-only-functions)
  - [Public Functions](#public-functions)
  - [Error Codes](#error-codes)
  - [Proposal Statuses](#proposal-statuses)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Overview

SirenGov is a Clarity smart contract that implements an emergency-grade governance system on the Stacks blockchain. Unlike conventional governance contracts that allow days or weeks of deliberation, SirenGov is purpose-built for situations where rapid collective action is required. Proposals are tagged with an urgency tier that determines both the length of the voting window and the quorum threshold required to pass. A guardian council can veto passed critical-tier proposals within a short window after close, and the contract owner retains a fully auditable emergency-mandate path as a last resort.

---

## Features

- Four urgency tiers ranging from approximately 10 minutes to 24 hours of voting time
- Escalating quorum requirements tied to each tier (10% to 40% of total supply)
- Simple majority (votes-for strictly greater than votes-against) combined with quorum for passage
- Abstain votes that count toward quorum but not toward the majority calculation
- Guardian council with a majority-threshold veto on passed critical-tier proposals
- Time-bounded veto window (50 blocks) and execution window (720 blocks) to prevent indefinite limbo
- Emergency-mandate function allowing the owner to bypass voting with full on-chain auditability
- Contract pause mechanism to halt proposal creation and voting in exceptional circumstances
- Owner-controlled voting-power assignment to simulate governance token snapshots
- Structured on-chain event emission for every state-changing action

---

## Architecture

### Urgency Tiers

Every proposal is assigned one of four tiers at creation time. The tier governs the voting window length in blocks and the minimum participation threshold.

| Tier | Constant | Approx. Window | Quorum (BPS) | Quorum (%) |
|------|----------|----------------|--------------|------------|
| 1 - Critical | `TIER-CRITICAL` | ~10 minutes (100 blocks) | 1000 | 10% |
| 2 - High | `TIER-HIGH` | ~1 hour (600 blocks) | 2000 | 20% |
| 3 - Elevated | `TIER-ELEVATED` | ~6 hours (3600 blocks) | 3000 | 30% |
| 4 - Standard | `TIER-STANDARD` | ~24 hours (14400 blocks) | 4000 | 40% |

Quorum is computed as `(total-voting-supply * quorum-bps) / 10000`. A proposal passes only when total votes cast meet or exceed the quorum threshold AND votes-for exceed votes-against.

### Proposal Lifecycle

```
create-proposal
      |
      v
  [ACTIVE] <-- cast-vote (any eligible voter)
      |
      | (end-block passed)
      v
finalize-proposal
      |
      +-- quorum + majority --> [PASSED]
      |                             |
      |                     cast-veto (guardians, critical tier only, within 50 blocks)
      |                             |
      |                   majority veto --> [VETOED]
      |                             |
      |                    no veto or non-critical
      |                             |
      |                     execute-proposal (within 720 blocks)
      |                             |
      |                         [EXECUTED]
      |
      +-- quorum or majority failed --> [FAILED]
```

### Guardian Veto

Up to ten guardians may be registered by the contract owner. After a critical-tier (`TIER-CRITICAL`) proposal is finalized with `STATUS-PASSED`, each guardian has `VETO-WINDOW-BLOCKS` (50 blocks, approximately 8 minutes) to cast an individual veto via `cast-veto`. When the number of guardian veto votes meets or exceeds `floor(guardian-count / 2) + 1` (a simple majority), the proposal is permanently marked `STATUS-VETOED` and cannot be executed.

Veto power is limited to critical-tier proposals only. Higher-numbered tiers (High, Elevated, Standard) cannot be vetoed through this mechanism.

### Emergency Mandate

The contract owner may call `issue-emergency-mandate` at any time to create a proposal that is immediately marked `STATUS-EXECUTED` without any voting period. This bypasses all quorum and majority checks. Every invocation emits an `emergency-mandate-issued` event containing the issuer principal, title, rationale, and block height. This on-chain record provides the public accountability layer that makes the power auditable and attributable.

---

## Contract Reference

### Read-Only Functions

#### `get-proposal`

```clarity
(get-proposal (proposal-id uint))
```

Returns the full proposal record as an optional map entry, or `none` if the proposal does not exist.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The numeric proposal identifier |

---

#### `get-vote-receipt`

```clarity
(get-vote-receipt (proposal-id uint) (voter principal))
```

Returns the vote choice and voting power recorded for a specific voter on a specific proposal.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The proposal to query |
| `voter` | `principal` | The voter's address |

---

#### `get-voter-power`

```clarity
(get-voter-power (account principal))
```

Returns the voting power assigned to an account. Returns `u0` if no power has been assigned.

| Parameter | Type | Description |
|-----------|------|-------------|
| `account` | `principal` | The account to query |

---

#### `get-proposal-status`

```clarity
(get-proposal-status (proposal-id uint))
```

Returns `(ok uint)` containing the current status code, or `ERR-PROPOSAL-NOT-FOUND` if the proposal does not exist.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The proposal to query |

---

#### `get-quorum-required`

```clarity
(get-quorum-required (tier uint))
```

Returns `(ok uint)` with the absolute number of votes required for quorum at the given tier, computed against the current `total-voting-supply`. Returns `ERR-INVALID-TIER` for unrecognized tier values.

| Parameter | Type | Description |
|-----------|------|-------------|
| `tier` | `uint` | One of `u1`, `u2`, `u3`, `u4` |

---

#### `get-guardian-info`

```clarity
(get-guardian-info (who principal))
```

Returns the guardian map entry for the given principal, including `active` status and `added-at` block height. Returns `none` if the address is not registered.

| Parameter | Type | Description |
|-----------|------|-------------|
| `who` | `principal` | The address to query |

---

#### `get-veto-count`

```clarity
(get-veto-count (proposal-id uint))
```

Returns the number of guardian veto votes accumulated for the given proposal. Returns `u0` if none have been cast.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The proposal to query |

---

#### `get-total-supply`

```clarity
(get-total-supply)
```

Returns the current `total-voting-supply` data variable used for quorum calculations.

---

#### `get-proposal-nonce`

```clarity
(get-proposal-nonce)
```

Returns the current proposal counter. The next proposal created will use `nonce + 1` as its ID.

---

#### `is-proposal-active`

```clarity
(is-proposal-active (proposal-id uint))
```

Returns `true` if the proposal exists, has `STATUS-ACTIVE`, and the current block height is at or before `end-block`. Returns `false` otherwise.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The proposal to query |

---

#### `get-tier-info`

```clarity
(get-tier-info (tier uint))
```

Returns `(ok { blocks: uint, quorum-bps: uint, quorum-abs: uint })` with the voting window length, quorum in basis points, and absolute quorum computed from the current supply. Returns `ERR-INVALID-TIER` for unrecognized tier values.

| Parameter | Type | Description |
|-----------|------|-------------|
| `tier` | `uint` | One of `u1`, `u2`, `u3`, `u4` |

---

### Public Functions

#### `set-total-voting-supply`

```clarity
(set-total-voting-supply (new-supply uint))
```

Updates the total governance token supply reference used in quorum calculations. Only the contract owner may call this function. The new supply must be greater than zero.

| Parameter | Type | Description |
|-----------|------|-------------|
| `new-supply` | `uint` | New total supply value |

Returns `(ok true)` on success.

---

#### `assign-voting-power`

```clarity
(assign-voting-power (account principal) (power uint))
```

Sets the voting power for an account, simulating what a token-contract snapshot would provide in a production integration. Only the contract owner may call this function. A power of `u0` effectively removes an account's ability to propose or vote.

| Parameter | Type | Description |
|-----------|------|-------------|
| `account` | `principal` | The account to configure |
| `power` | `uint` | The voting power to assign |

Returns `(ok true)` on success.

---

#### `set-paused`

```clarity
(set-paused (paused bool))
```

Pauses or unpauses the contract. While paused, `create-proposal` and `cast-vote` are blocked. `finalize-proposal`, `cast-veto`, and `execute-proposal` are not affected by the pause state. Only the contract owner may call this function.

| Parameter | Type | Description |
|-----------|------|-------------|
| `paused` | `bool` | `true` to pause, `false` to resume |

Returns `(ok true)` on success.

---

#### `add-guardian`

```clarity
(add-guardian (who principal))
```

Registers a new guardian. The contract supports a maximum of ten active guardians (`MAX-GUARDIANS`). The address must not already be registered. Only the contract owner may call this function.

Emits: `guardian-added` event.

| Parameter | Type | Description |
|-----------|------|-------------|
| `who` | `principal` | The address to register as guardian |

Returns `(ok true)` on success.

---

#### `remove-guardian`

```clarity
(remove-guardian (who principal))
```

Deactivates a registered guardian. The guardian's map entry remains with `active: false` and `added-at: u0`. The `guardian-count` variable is decremented. Only the contract owner may call this function.

Emits: `guardian-removed` event.

| Parameter | Type | Description |
|-----------|------|-------------|
| `who` | `principal` | The guardian address to deactivate |

Returns `(ok true)` on success.

---

#### `create-proposal`

```clarity
(create-proposal (title (string-ascii 80)) (description (string-ascii 512)) (tier uint))
```

Creates a new emergency proposal. The caller must have non-zero voting power. The contract must not be paused. The proposal is immediately active from the current block height through `current-block + tier-blocks`.

Emits: `proposal-created` event.

| Parameter | Type | Description |
|-----------|------|-------------|
| `title` | `string-ascii 80` | Non-empty proposal title, max 80 characters |
| `description` | `string-ascii 512` | Non-empty proposal description, max 512 characters |
| `tier` | `uint` | Urgency tier: `u1` (Critical), `u2` (High), `u3` (Elevated), `u4` (Standard) |

Returns `(ok uint)` containing the new proposal ID on success.

---

#### `cast-vote`

```clarity
(cast-vote (proposal-id uint) (vote-choice uint))
```

Records a vote on an active proposal. Each account may vote exactly once per proposal. The full voting power of the caller at the time of the transaction is applied. The contract must not be paused.

Emits: `vote-cast` event.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The proposal to vote on |
| `vote-choice` | `uint` | `u1` = For, `u2` = Against, `u3` = Abstain |

Returns `(ok true)` on success.

---

#### `finalize-proposal`

```clarity
(finalize-proposal (proposal-id uint))
```

Closes voting and determines the proposal outcome. May be called by any principal once `stacks-block-height` is strictly greater than `end-block`. Sets status to `STATUS-PASSED` if quorum is met and votes-for exceed votes-against; otherwise sets `STATUS-FAILED`. Records `close-block` at the current height.

Emits: `proposal-finalized` event.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The proposal to finalize |

Returns `(ok uint)` containing the resulting status code (`u2` for passed, `u3` for failed).

---

#### `cast-veto`

```clarity
(cast-veto (proposal-id uint))
```

Allows a registered, active guardian to cast a veto vote on a passed critical-tier proposal. Must be called within `VETO-WINDOW-BLOCKS` (50 blocks) of `close-block`. Each guardian may veto a given proposal only once. When the number of veto votes reaches the guardian majority threshold (`floor(guardian-count / 2) + 1`), the proposal is immediately set to `STATUS-VETOED`.

Emits: `veto-cast` event on each call. Emits: `proposal-vetoed` event when threshold is reached.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The passed critical proposal to veto |

Returns `(ok uint)` containing the running veto count after the call.

---

#### `execute-proposal`

```clarity
(execute-proposal (proposal-id uint))
```

Marks a passed, non-vetoed proposal as executed. Must be called within `EXECUTION-WINDOW-BLOCKS` (720 blocks) of `close-block`. May be called by any principal. In production, this function would dispatch on-chain actions through a trait interface; in the current implementation it updates state and emits an auditable event.

Emits: `proposal-executed` event.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | The passed proposal to execute |

Returns `(ok true)` on success.

---

#### `issue-emergency-mandate`

```clarity
(issue-emergency-mandate (title (string-ascii 80)) (description (string-ascii 512)) (rationale (string-ascii 256)))
```

Issues an emergency mandate on behalf of the contract owner. Bypasses all voting, quorum, and tier logic. Creates a proposal record that is immediately marked `STATUS-EXECUTED`. Only the contract owner may call this function. Every invocation is permanently recorded on-chain with a rationale field for public accountability.

Emits: `emergency-mandate-issued` event.

| Parameter | Type | Description |
|-----------|------|-------------|
| `title` | `string-ascii 80` | Non-empty mandate title, max 80 characters |
| `description` | `string-ascii 512` | Non-empty mandate description, max 512 characters |
| `rationale` | `string-ascii 256` | Justification for bypassing the voting process, max 256 characters |

Returns `(ok uint)` containing the mandate's proposal ID on success.

---

### Error Codes

| Constant | Code | Meaning |
|----------|------|---------|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller is not the contract owner, or the contract is paused |
| `ERR-PROPOSAL-NOT-FOUND` | `u101` | No proposal exists with the given ID |
| `ERR-PROPOSAL-ACTIVE` | `u102` | Proposal voting window has not yet closed |
| `ERR-PROPOSAL-EXPIRED` | `u103` | Proposal voting window has already closed |
| `ERR-PROPOSAL-CLOSED` | `u104` | Proposal is not in a state that allows the requested operation |
| `ERR-ALREADY-VOTED` | `u105` | Caller has already cast a vote (or veto) on this proposal |
| `ERR-INVALID-TIER` | `u106` | Tier value is not one of `u1`, `u2`, `u3`, `u4`; also used for invalid vote choices |
| `ERR-QUORUM-NOT-MET` | `u107` | Reserved for external consumers; quorum check is internal |
| `ERR-NOT-GUARDIAN` | `u108` | Caller is not a registered, active guardian |
| `ERR-GUARDIAN-EXISTS` | `u109` | Address is already registered as a guardian, or the guardian cap is reached |
| `ERR-GUARDIAN-NOT-FOUND` | `u110` | Address is not a registered, active guardian |
| `ERR-INVALID-DURATION` | `u111` | Reserved |
| `ERR-VETO-WINDOW-CLOSED` | `u112` | The veto window has passed for this proposal |
| `ERR-ALREADY-EXECUTED` | `u113` | Proposal has already been executed |
| `ERR-EXECUTION-WINDOW` | `u114` | The execution window has passed for this proposal |
| `ERR-INVALID-TITLE` | `u115` | Title is an empty string |
| `ERR-INVALID-DESCRIPTION` | `u116` | Description is an empty string |
| `ERR-ZERO-VOTING-POWER` | `u117` | Caller has no assigned voting power |

---

### Proposal Statuses

| Constant | Value | Meaning |
|----------|-------|---------|
| `STATUS-ACTIVE` | `u1` | Voting is open |
| `STATUS-PASSED` | `u2` | Quorum and majority were met; awaiting execution or veto |
| `STATUS-FAILED` | `u3` | Quorum or majority was not met |
| `STATUS-EXECUTED` | `u4` | Proposal actions have been executed |
| `STATUS-VETOED` | `u5` | Guardian council vetoed the proposal |

---

## Installation

SirenGov is developed and tested using [Clarinet](https://github.com/hirosystems/clarinet), the Clarity smart contract development toolkit.

**Requirements**

- [Clarinet](https://github.com/hirosystems/clarinet/releases) v2.0.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for Clarinet's Deno-based test runner)

**Install Clarinet**

Using Homebrew on macOS:

```bash
brew install clarinet
```

Using the installer script on Linux:

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64-glibc.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

Verify the installation:

```bash
clarinet --version
```

**Clone and initialize the project**

```bash
git clone https://github.com/your-org/sirengov.git
cd sirengov
```

If you are integrating SirenGov into an existing Clarinet project, copy `contracts/siren-gov.clar` into your project's `contracts/` directory and add the following entry to `Clarinet.toml`:

```toml
[contracts.siren-gov]
path = "contracts/siren-gov.clar"
clarity_version = 3
epoch = "3.0"
```

---

## Running Tests

Start the Clarinet console to interact with the contract in a sandboxed environment:

```bash
clarinet console
```

Inside the console, you can call any function directly. For example, to assign voting power and create a critical-tier proposal:

```clarity
(contract-call? .siren-gov assign-voting-power tx-sender u50000)
(contract-call? .siren-gov create-proposal "Emergency patch 001" "Patch the oracle feed aggregation bug." u1)
```

Run the automated test suite:

```bash
clarinet test
```

To check contract syntax and type correctness without running tests:

```bash
clarinet check
```

---

## Deployment

**Testnet**

Ensure your `Stacks.toml` (or the deployment plan) targets the testnet and that your deployer account is funded with STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

Generate a deployment plan:

```bash
clarinet deployments generate --testnet
```

Apply the deployment:

```bash
clarinet deployments apply --testnet
```

**Mainnet**

Generate a mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

Review the generated plan in `deployments/default.mainnet-plan.yaml` before proceeding. Verify the deployer address, nonce, and fee settings, then apply:

```bash
clarinet deployments apply --mainnet
```

**Post-deployment setup**

After the contract is deployed, the deployer address is permanently set as `CONTRACT-OWNER`. Complete the following steps to make the contract operational:

1. Set the total voting supply to match your governance token's circulating supply:

```clarity
(contract-call? .siren-gov set-total-voting-supply u10000000)
```

2. Assign voting power to participant accounts (or integrate a token snapshot):

```clarity
(contract-call? .siren-gov assign-voting-power 'SP... u100000)
```

3. Register the initial guardian council:

```clarity
(contract-call? .siren-gov add-guardian 'SP...)
(contract-call? .siren-gov add-guardian 'SP...)
(contract-call? .siren-gov add-guardian 'SP...)
```

4. Verify the configuration using the read-only functions:

```clarity
(contract-call? .siren-gov get-total-supply)
(contract-call? .siren-gov get-tier-info u1)
(contract-call? .siren-gov get-guardian-info 'SP...)
```

---

## Security Considerations

**Voting power is owner-controlled.** The current implementation assigns voting power through an owner-callable function rather than reading directly from a token contract. For production use, replace `assign-voting-power` and `get-voter-power` with a read from an SIP-010 fungible token contract using a snapshot block to prevent vote manipulation.

**The emergency mandate is unrestricted.** `issue-emergency-mandate` can be called at any time by the contract owner with no on-chain check beyond authorization. Governance communities should establish off-chain policies and multi-sig controls over the deployer key to constrain its use.

**Guardian majority uses the live guardian count.** The veto threshold is computed from `guardian-count` at the time `cast-veto` is called. Adding or removing guardians between veto votes will shift the threshold. The owner should not modify the guardian set while a veto window is open.

**Execution and veto windows are fixed at deployment.** `EXECUTION-WINDOW-BLOCKS` (720) and `VETO-WINDOW-BLOCKS` (50) are compile-time constants and cannot be changed after deployment. Evaluate these durations against your network's expected block times before deploying to mainnet.

**The contract is not upgradeable.** There is no proxy pattern or migration path. A new version of SirenGov must be deployed as a separate contract, with governance power migrated accordingly.