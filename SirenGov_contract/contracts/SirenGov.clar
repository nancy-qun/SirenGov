;; SirenGov - Time-Critical Voting Under Duress
;; Powers urgent community decisions, incident-response triage, and emergency mandates.
;; Proposals have short voting windows, escalating quorum tiers, and an emergency-override path.

;; ---------------------------------------------------------------------------
;; Constants
;; ---------------------------------------------------------------------------

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-PROPOSAL-NOT-FOUND    (err u101))
(define-constant ERR-PROPOSAL-ACTIVE       (err u102))
(define-constant ERR-PROPOSAL-EXPIRED      (err u103))
(define-constant ERR-PROPOSAL-CLOSED       (err u104))
(define-constant ERR-ALREADY-VOTED         (err u105))
(define-constant ERR-INVALID-TIER          (err u106))
(define-constant ERR-QUORUM-NOT-MET        (err u107))
(define-constant ERR-NOT-GUARDIAN          (err u108))
(define-constant ERR-GUARDIAN-EXISTS       (err u109))
(define-constant ERR-GUARDIAN-NOT-FOUND    (err u110))
(define-constant ERR-INVALID-DURATION      (err u111))
(define-constant ERR-VETO-WINDOW-CLOSED    (err u112))
(define-constant ERR-ALREADY-EXECUTED      (err u113))
(define-constant ERR-EXECUTION-WINDOW      (err u114))
(define-constant ERR-INVALID-TITLE         (err u115))
(define-constant ERR-INVALID-DESCRIPTION   (err u116))
(define-constant ERR-ZERO-VOTING-POWER     (err u117))

;; Urgency tiers - define voting window length in blocks and quorum thresholds
;; Tier 1 - CRITICAL  : ~10 min window (100 blocks),  10% quorum of total supply
;; Tier 2 - HIGH      : ~1 hr  window  (600 blocks),  20% quorum
;; Tier 3 - ELEVATED  : ~6 hr  window  (3600 blocks), 30% quorum
;; Tier 4 - STANDARD  : ~24 hr window  (14400 blocks), 40% quorum
(define-constant TIER-CRITICAL  u1)
(define-constant TIER-HIGH      u2)
(define-constant TIER-ELEVATED  u3)
(define-constant TIER-STANDARD  u4)

(define-constant TIER-CRITICAL-BLOCKS  u100)
(define-constant TIER-HIGH-BLOCKS      u600)
(define-constant TIER-ELEVATED-BLOCKS  u3600)
(define-constant TIER-STANDARD-BLOCKS  u14400)

;; Quorum basis points (out of 10000) applied to total-voting-supply
(define-constant TIER-CRITICAL-QUORUM-BPS  u1000)
(define-constant TIER-HIGH-QUORUM-BPS      u2000)
(define-constant TIER-ELEVATED-QUORUM-BPS  u3000)
(define-constant TIER-STANDARD-QUORUM-BPS  u4000)

;; After a proposal passes, execution is allowed within this many blocks
(define-constant EXECUTION-WINDOW-BLOCKS u720)

;; Guardians may veto a passed critical proposal within this many blocks after close
(define-constant VETO-WINDOW-BLOCKS u50)

;; Maximum number of guardians allowed
(define-constant MAX-GUARDIANS u10)

;; Proposal statuses
(define-constant STATUS-ACTIVE    u1)
(define-constant STATUS-PASSED    u2)
(define-constant STATUS-FAILED    u3)
(define-constant STATUS-EXECUTED  u4)
(define-constant STATUS-VETOED    u5)

;; ---------------------------------------------------------------------------
;; Data variables
;; ---------------------------------------------------------------------------

(define-data-var proposal-nonce      uint u0)
(define-data-var total-voting-supply uint u1000000) ;; governance token total supply
(define-data-var guardian-count      uint u0)
(define-data-var contract-paused     bool false)

;; ---------------------------------------------------------------------------
;; Data maps
;; ---------------------------------------------------------------------------

(define-map proposals
  { proposal-id: uint }
  {
    proposer:      principal,
    title:         (string-ascii 80),
    description:   (string-ascii 512),
    tier:          uint,
    start-block:   uint,
    end-block:     uint,
    votes-for:     uint,
    votes-against: uint,
    votes-abstain: uint,
    total-votes:   uint,
    status:        uint,
    executed:      bool,
    vetoed:        bool,
    close-block:   uint   ;; block at which the proposal was finalized
  }
)

;; Track each voter's choice per proposal: u1=for, u2=against, u3=abstain
(define-map voter-receipts
  { proposal-id: uint, voter: principal }
  { vote: uint, power: uint }
)

;; Voting power snapshot: in production this would be derived from a token
;; contract; here the owner can assign power to simulate a governance token.
(define-map voting-power
  { account: principal }
  { power: uint }
)

;; Guardian registry
(define-map guardians
  { guardian: principal }
  { active: bool, added-at: uint }
)

;; Veto records per guardian per proposal
(define-map veto-votes
  { proposal-id: uint, guardian: principal }
  { vetoed-at: uint }
)

;; Running veto tally per proposal
(define-map veto-count
  { proposal-id: uint }
  { count: uint }
)

;; ---------------------------------------------------------------------------
;; Private helpers
;; ---------------------------------------------------------------------------

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-guardian (who principal))
  (match (map-get? guardians { guardian: who })
    entry (get active entry)
    false
  )
)

(define-private (get-tier-blocks (tier uint))
  (if (is-eq tier TIER-CRITICAL)
    TIER-CRITICAL-BLOCKS
    (if (is-eq tier TIER-HIGH)
      TIER-HIGH-BLOCKS
      (if (is-eq tier TIER-ELEVATED)
        TIER-ELEVATED-BLOCKS
        TIER-STANDARD-BLOCKS
      )
    )
  )
)

(define-private (get-tier-quorum-bps (tier uint))
  (if (is-eq tier TIER-CRITICAL)
    TIER-CRITICAL-QUORUM-BPS
    (if (is-eq tier TIER-HIGH)
      TIER-HIGH-QUORUM-BPS
      (if (is-eq tier TIER-ELEVATED)
        TIER-ELEVATED-QUORUM-BPS
        TIER-STANDARD-QUORUM-BPS
      )
    )
  )
)

(define-private (valid-tier (tier uint))
  (or
    (is-eq tier TIER-CRITICAL)
    (or
      (is-eq tier TIER-HIGH)
      (or
        (is-eq tier TIER-ELEVATED)
        (is-eq tier TIER-STANDARD)
      )
    )
  )
)

;; Compute required quorum as raw vote count
(define-private (required-quorum (tier uint))
  (let (
    (bps   (get-tier-quorum-bps tier))
    (total (var-get total-voting-supply))
  )
    ;; (bps / 10000) * total using integer arithmetic
    (/ (* total bps) u10000)
  )
)

(define-private (quorum-met (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (>= (get total-votes p) (required-quorum (get tier p)))
    false
  )
)

;; Majority: votes-for strictly greater than votes-against
(define-private (majority-passed (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (> (get votes-for p) (get votes-against p))
    false
  )
)

;; ---------------------------------------------------------------------------
;; Read-only functions
;; ---------------------------------------------------------------------------

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-vote-receipt (proposal-id uint) (voter principal))
  (map-get? voter-receipts { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-voter-power (account principal))
  (default-to u0 (get power (map-get? voting-power { account: account })))
)

(define-read-only (get-proposal-status (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (ok (get status p))
    ERR-PROPOSAL-NOT-FOUND
  )
)

(define-read-only (get-quorum-required (tier uint))
  (if (valid-tier tier)
    (ok (required-quorum tier))
    ERR-INVALID-TIER
  )
)

(define-read-only (get-guardian-info (who principal))
  (map-get? guardians { guardian: who })
)

(define-read-only (get-veto-count (proposal-id uint))
  (default-to u0 (get count (map-get? veto-count { proposal-id: proposal-id })))
)

(define-read-only (get-total-supply)
  (var-get total-voting-supply)
)

(define-read-only (get-proposal-nonce)
  (var-get proposal-nonce)
)

(define-read-only (is-proposal-active (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (and
        (is-eq (get status p) STATUS-ACTIVE)
        (<= stacks-block-height (get end-block p))
      )
    false
  )
)

(define-read-only (get-tier-info (tier uint))
  (if (valid-tier tier)
    (ok {
      blocks:     (get-tier-blocks tier),
      quorum-bps: (get-tier-quorum-bps tier),
      quorum-abs: (required-quorum tier)
    })
    ERR-INVALID-TIER
  )
)

;; ---------------------------------------------------------------------------
;; Owner administration
;; ---------------------------------------------------------------------------

;; Set total voting supply (governance token supply reference)
(define-public (set-total-voting-supply (new-supply uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> new-supply u0) ERR-ZERO-VOTING-POWER)
    (var-set total-voting-supply new-supply)
    (ok true)
  )
)

;; Assign voting power to an account (simulates token-based snapshot)
(define-public (assign-voting-power (account principal) (power uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (map-set voting-power { account: account } { power: power })
    (ok true)
  )
)

;; Pause or unpause the contract
(define-public (set-paused (paused bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (var-set contract-paused paused)
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Guardian management
;; ---------------------------------------------------------------------------

(define-public (add-guardian (who principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (< (var-get guardian-count) MAX-GUARDIANS) ERR-GUARDIAN-EXISTS)
    (asserts! (is-none (map-get? guardians { guardian: who })) ERR-GUARDIAN-EXISTS)
    (map-set guardians
      { guardian: who }
      { active: true, added-at: stacks-block-height }
    )
    (var-set guardian-count (+ (var-get guardian-count) u1))
    (print {
      event:     "guardian-added",
      guardian:  who,
      block:     stacks-block-height
    })
    (ok true)
  )
)

(define-public (remove-guardian (who principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-guardian who) ERR-GUARDIAN-NOT-FOUND)
    (map-set guardians { guardian: who } { active: false, added-at: u0 })
    (var-set guardian-count (- (var-get guardian-count) u1))
    (print {
      event:    "guardian-removed",
      guardian: who,
      block:    stacks-block-height
    })
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Proposal lifecycle
;; ---------------------------------------------------------------------------

;; Create a new emergency proposal.
;; Anyone with non-zero voting power may propose.
(define-public (create-proposal
    (title       (string-ascii 80))
    (description (string-ascii 512))
    (tier        uint)
  )
  (let (
    (pid      (+ (var-get proposal-nonce) u1))
    (start    stacks-block-height)
    (duration (get-tier-blocks tier))
    (end      (+ stacks-block-height duration))
  )
    (asserts! (not (var-get contract-paused))      ERR-NOT-AUTHORIZED)
    (asserts! (valid-tier tier)                    ERR-INVALID-TIER)
    (asserts! (> (len title) u0)                   ERR-INVALID-TITLE)
    (asserts! (> (len description) u0)             ERR-INVALID-DESCRIPTION)
    (asserts! (> (get-voter-power tx-sender) u0)   ERR-ZERO-VOTING-POWER)
    (map-set proposals
      { proposal-id: pid }
      {
        proposer:      tx-sender,
        title:         title,
        description:   description,
        tier:          tier,
        start-block:   start,
        end-block:     end,
        votes-for:     u0,
        votes-against: u0,
        votes-abstain: u0,
        total-votes:   u0,
        status:        STATUS-ACTIVE,
        executed:      false,
        vetoed:        false,
        close-block:   u0
      }
    )
    (var-set proposal-nonce pid)
    (print {
      event:       "proposal-created",
      proposal-id: pid,
      proposer:    tx-sender,
      tier:        tier,
      start-block: start,
      end-block:   end
    })
    (ok pid)
  )
)

;; Cast a vote on an active proposal.
;; vote-choice: u1 = for, u2 = against, u3 = abstain
(define-public (cast-vote (proposal-id uint) (vote-choice uint))
  (let (
    (voter-power (get-voter-power tx-sender))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts!
      (or (is-eq vote-choice u1)
        (or (is-eq vote-choice u2)
            (is-eq vote-choice u3)))
      ERR-INVALID-TIER
    )
    (asserts! (> voter-power u0) ERR-ZERO-VOTING-POWER)
    (asserts!
      (is-none (map-get? voter-receipts { proposal-id: proposal-id, voter: tx-sender }))
      ERR-ALREADY-VOTED
    )
    (match (map-get? proposals { proposal-id: proposal-id })
      p (begin
          (asserts! (is-eq (get status p) STATUS-ACTIVE)          ERR-PROPOSAL-CLOSED)
          (asserts! (<= stacks-block-height (get end-block p))     ERR-PROPOSAL-EXPIRED)
          ;; Record receipt
          (map-set voter-receipts
            { proposal-id: proposal-id, voter: tx-sender }
            { vote: vote-choice, power: voter-power }
          )
          ;; Update tallies
          (map-set proposals
            { proposal-id: proposal-id }
            (merge p {
              votes-for:     (if (is-eq vote-choice u1)
                               (+ (get votes-for p) voter-power)
                               (get votes-for p)),
              votes-against: (if (is-eq vote-choice u2)
                               (+ (get votes-against p) voter-power)
                               (get votes-against p)),
              votes-abstain: (if (is-eq vote-choice u3)
                               (+ (get votes-abstain p) voter-power)
                               (get votes-abstain p)),
              total-votes:   (+ (get total-votes p) voter-power)
            })
          )
          (print {
            event:       "vote-cast",
            proposal-id: proposal-id,
            voter:       tx-sender,
            choice:      vote-choice,
            power:       voter-power
          })
          (ok true)
        )
      ERR-PROPOSAL-NOT-FOUND
    )
  )
)

;; Finalize a proposal after its voting window has closed.
;; Anyone may call this once the end-block has passed.
(define-public (finalize-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (begin
        (asserts! (is-eq (get status p) STATUS-ACTIVE)      ERR-PROPOSAL-CLOSED)
        (asserts! (> stacks-block-height (get end-block p)) ERR-PROPOSAL-ACTIVE)
        (let (
          (q-met  (quorum-met proposal-id))
          (maj    (majority-passed proposal-id))
          (passed (and q-met maj))
          (new-status (if passed STATUS-PASSED STATUS-FAILED))
        )
          (map-set proposals
            { proposal-id: proposal-id }
            (merge p {
              status:      new-status,
              close-block: stacks-block-height
            })
          )
          (print {
            event:        "proposal-finalized",
            proposal-id:  proposal-id,
            status:       new-status,
            votes-for:    (get votes-for p),
            votes-against:(get votes-against p),
            votes-abstain:(get votes-abstain p),
            total-votes:  (get total-votes p),
            quorum-req:   (required-quorum (get tier p)),
            quorum-met:   q-met,
            majority-met: maj
          })
          (ok new-status)
        )
      )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; ---------------------------------------------------------------------------
;; Guardian veto (critical-tier only, within VETO-WINDOW-BLOCKS after close)
;; ---------------------------------------------------------------------------
;; A guardian may veto a PASSED critical proposal within the veto window.
;; A simple majority of active guardians is required to fully veto.

(define-public (cast-veto (proposal-id uint))
  (begin
    (asserts! (is-guardian tx-sender) ERR-NOT-GUARDIAN)
    (asserts!
      (is-none (map-get? veto-votes { proposal-id: proposal-id, guardian: tx-sender }))
      ERR-ALREADY-VOTED
    )
    (match (map-get? proposals { proposal-id: proposal-id })
      p (begin
          (asserts! (is-eq (get status p) STATUS-PASSED) ERR-PROPOSAL-CLOSED)
          (asserts! (is-eq (get tier p) TIER-CRITICAL)   ERR-INVALID-TIER)
          (asserts!
            (<= stacks-block-height
                (+ (get close-block p) VETO-WINDOW-BLOCKS))
            ERR-VETO-WINDOW-CLOSED
          )
          ;; Record this guardian's veto
          (map-set veto-votes
            { proposal-id: proposal-id, guardian: tx-sender }
            { vetoed-at: stacks-block-height }
          )
          (let (
            (current-count (get-veto-count proposal-id))
            (new-count     (+ current-count u1))
            (gc            (var-get guardian-count))
            ;; Majority threshold: more than half of active guardians
            (threshold     (+ (/ gc u2) u1))
          )
            (map-set veto-count { proposal-id: proposal-id } { count: new-count })
            ;; If threshold reached, mark proposal as vetoed
            (if (>= new-count threshold)
              (begin
                (map-set proposals
                  { proposal-id: proposal-id }
                  (merge p { status: STATUS-VETOED, vetoed: true })
                )
                (print {
                  event:       "proposal-vetoed",
                  proposal-id: proposal-id,
                  veto-count:  new-count,
                  threshold:   threshold
                })
                true
              )
              true
            )
            (print {
              event:       "veto-cast",
              proposal-id: proposal-id,
              guardian:    tx-sender,
              veto-count:  new-count,
              threshold:   threshold
            })
            (ok new-count)
          )
        )
      ERR-PROPOSAL-NOT-FOUND
    )
  )
)

;; ---------------------------------------------------------------------------
;; Execution
;; ---------------------------------------------------------------------------
;; Mark a passed, non-vetoed proposal as executed within the execution window.
;; In production this would trigger on-chain actions via a trait call;
;; here we record state and emit an auditable event.

(define-public (execute-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (begin
        (asserts! (is-eq (get status p) STATUS-PASSED) ERR-PROPOSAL-CLOSED)
        (asserts! (not (get executed p))               ERR-ALREADY-EXECUTED)
        (asserts! (not (get vetoed p))                 ERR-PROPOSAL-CLOSED)
        ;; Must execute within the execution window after finalization
        (asserts!
          (<= stacks-block-height
              (+ (get close-block p) EXECUTION-WINDOW-BLOCKS))
          ERR-EXECUTION-WINDOW
        )
        (map-set proposals
          { proposal-id: proposal-id }
          (merge p { status: STATUS-EXECUTED, executed: true })
        )
        (print {
          event:       "proposal-executed",
          proposal-id: proposal-id,
          executor:    tx-sender,
          block:       stacks-block-height
        })
        (ok true)
      )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; ---------------------------------------------------------------------------
;; Emergency mandate (owner fast-track)
;; ---------------------------------------------------------------------------
;; The contract owner may issue an emergency mandate that bypasses the normal
;; voting process entirely. This is a last-resort mechanism; every invocation
;; emits a loud, auditable on-chain event for public accountability.

(define-public (issue-emergency-mandate
    (title       (string-ascii 80))
    (description (string-ascii 512))
    (rationale   (string-ascii 256))
  )
  (begin
    (asserts! (is-owner)               ERR-NOT-AUTHORIZED)
    (asserts! (> (len title) u0)       ERR-INVALID-TITLE)
    (asserts! (> (len description) u0) ERR-INVALID-DESCRIPTION)
    (let (
      (pid (+ (var-get proposal-nonce) u1))
    )
      (map-set proposals
        { proposal-id: pid }
        {
          proposer:      tx-sender,
          title:         title,
          description:   description,
          tier:          TIER-CRITICAL,
          start-block:   stacks-block-height,
          end-block:     stacks-block-height,
          votes-for:     u0,
          votes-against: u0,
          votes-abstain: u0,
          total-votes:   u0,
          status:        STATUS-EXECUTED,
          executed:      true,
          vetoed:        false,
          close-block:   stacks-block-height
        }
      )
      (var-set proposal-nonce pid)
      (print {
        event:       "emergency-mandate-issued",
        proposal-id: pid,
        issuer:      tx-sender,
        title:       title,
        rationale:   rationale,
        block:       stacks-block-height
      })
      (ok pid)
    )
  )
)
