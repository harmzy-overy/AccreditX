;; AccreditX - Academic Program Accreditation Governance Contract
;; Governs academic program approval workflows with on-chain review panels
;; and accreditation-milestone tracking on the Stacks blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED          (err u100))
(define-constant ERR-NOT-FOUND               (err u101))
(define-constant ERR-ALREADY-EXISTS          (err u102))
(define-constant ERR-INVALID-STATUS          (err u103))
(define-constant ERR-INVALID-PARAMS          (err u104))
(define-constant ERR-ALREADY-VOTED           (err u105))
(define-constant ERR-PANEL-FULL              (err u106))
(define-constant ERR-QUORUM-NOT-MET          (err u107))
(define-constant ERR-MILESTONE-LOCKED        (err u108))
(define-constant ERR-REVIEW-PERIOD-ACTIVE    (err u109))
(define-constant ERR-REVIEW-PERIOD-EXPIRED   (err u110))
(define-constant ERR-NOT-PANEL-MEMBER        (err u111))
(define-constant ERR-PROGRAM-NOT-ACTIVE      (err u112))
(define-constant ERR-ALREADY-PANELIST        (err u113))
(define-constant ERR-SELF-VOTE               (err u114))

;; Program status codes
(define-constant STATUS-DRAFT       u0)
(define-constant STATUS-SUBMITTED   u1)
(define-constant STATUS-IN-REVIEW   u2)
(define-constant STATUS-APPROVED    u3)
(define-constant STATUS-REJECTED    u4)
(define-constant STATUS-SUSPENDED   u5)
(define-constant STATUS-REVOKED     u6)

;; Milestone status codes
(define-constant MILESTONE-PENDING    u0)
(define-constant MILESTONE-ACHIEVED   u1)
(define-constant MILESTONE-MISSED     u2)
(define-constant MILESTONE-WAIVED     u3)

;; Vote types
(define-constant VOTE-APPROVE  u1)
(define-constant VOTE-REJECT   u2)
(define-constant VOTE-ABSTAIN  u3)

;; Panel configuration
(define-constant MAX-PANEL-SIZE         u9)
(define-constant MIN-PANEL-SIZE         u3)
(define-constant DEFAULT-REVIEW-BLOCKS  u1440)  ;; ~10 days at ~10 min/block
(define-constant RENEWAL-REVIEW-BLOCKS  u720)   ;; ~5 days for renewals

;; Accreditation tiers
(define-constant TIER-PROVISIONAL  u1)
(define-constant TIER-STANDARD     u2)
(define-constant TIER-EXCELLENCE   u3)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var program-counter     uint u0)
(define-data-var panel-counter       uint u0)
(define-data-var milestone-counter   uint u0)
(define-data-var appeal-counter      uint u0)
(define-data-var review-fee          uint u1000000)  ;; 1 STX in microSTX
(define-data-var accreditation-fee   uint u5000000)  ;; 5 STX in microSTX
(define-data-var protocol-paused     bool false)
(define-data-var treasury            principal CONTRACT-OWNER)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Institutions that can submit programs
(define-map institutions
  { institution-id: principal }
  {
    name:             (string-ascii 128),
    accredited:       bool,
    program-count:    uint,
    registered-at:    uint,
    active:           bool
  }
)

;; Academic programs submitted for accreditation
(define-map programs
  { program-id: uint }
  {
    institution:      principal,
    name:             (string-ascii 128),
    discipline:       (string-ascii 64),
    level:            (string-ascii 32),   ;; e.g. "undergraduate", "graduate", "doctoral"
    status:           uint,
    tier:             uint,
    panel-id:         uint,
    submitted-at:     uint,
    reviewed-at:      uint,
    approved-at:      uint,
    expires-at:       uint,
    renewal-count:    uint,
    description-hash: (buff 32)            ;; SHA-256 of off-chain program document
  }
)

;; Review panels composed of accreditors
(define-map panels
  { panel-id: uint }
  {
    name:              (string-ascii 64),
    discipline:        (string-ascii 64),
    chair:             principal,
    member-count:      uint,
    active:            bool,
    created-at:        uint,
    reviews-completed: uint
  }
)

;; Panel memberships
(define-map panel-members
  { panel-id: uint, member: principal }
  {
    joined-at:   uint,
    active:      bool,
    votes-cast:  uint
  }
)

;; Review sessions tied to a program
(define-map reviews
  { program-id: uint, review-round: uint }
  {
    panel-id:         uint,
    opened-at:        uint,
    closes-at:        uint,
    vote-approve:     uint,
    vote-reject:      uint,
    vote-abstain:     uint,
    quorum-required:  uint,
    finalized:        bool,
    outcome:          uint   ;; STATUS-APPROVED or STATUS-REJECTED
  }
)

;; Per-reviewer vote record (prevents double-voting)
(define-map review-votes
  { program-id: uint, review-round: uint, reviewer: principal }
  {
    vote:       uint,
    rationale:  (string-ascii 256),
    cast-at:    uint
  }
)

;; Review rounds per program
(define-map program-review-round
  { program-id: uint }
  { round: uint }
)

;; Accreditation milestones for approved programs
(define-map milestones
  { milestone-id: uint }
  {
    program-id:       uint,
    title:            (string-ascii 128),
    description-hash: (buff 32),
    due-block:        uint,
    status:           uint,
    verified-by:      (optional principal),
    verified-at:      uint,
    evidence-hash:    (optional (buff 32))
  }
)

;; Milestone count per program
(define-map program-milestone-count
  { program-id: uint }
  { count: uint }
)

;; Accreditor registry (addresses allowed to sit on panels)
(define-map accreditors
  { accreditor: principal }
  {
    name:         (string-ascii 64),
    expertise:    (string-ascii 64),
    active:       bool,
    panels-count: uint,
    added-at:     uint,
    added-by:     principal
  }
)

;; Appeals against rejection decisions
(define-map appeals
  { appeal-id: uint }
  {
    program-id:  uint,
    appellant:   principal,
    grounds:     (string-ascii 512),
    filed-at:    uint,
    resolved:    bool,
    upheld:      bool,
    resolved-by: (optional principal),
    resolved-at: uint
  }
)

;; Track active appeal per program (only one at a time)
(define-map program-appeal
  { program-id: uint }
  { appeal-id: uint }
)

;; Admin role mapping
(define-map admins
  { admin: principal }
  { active: bool, added-at: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-admin (caller principal))
  (or
    (is-eq caller CONTRACT-OWNER)
    (default-to false (get active (map-get? admins { admin: caller })))
  )
)

(define-private (is-institution (caller principal))
  (match (map-get? institutions { institution-id: caller })
    inst (get active inst)
    false
  )
)

(define-private (is-accreditor (caller principal))
  (match (map-get? accreditors { accreditor: caller })
    acc (get active acc)
    false
  )
)

(define-private (is-panel-chair (caller principal) (panel-id uint))
  (match (map-get? panels { panel-id: panel-id })
    panel (is-eq caller (get chair panel))
    false
  )
)

(define-private (is-panel-member (caller principal) (panel-id uint))
  (match (map-get? panel-members { panel-id: panel-id, member: caller })
    pm (get active pm)
    false
  )
)

(define-private (get-review-round (program-id uint))
  (default-to u0
    (get round (map-get? program-review-round { program-id: program-id }))
  )
)

(define-private (get-milestone-count (program-id uint))
  (default-to u0
    (get count (map-get? program-milestone-count { program-id: program-id }))
  )
)

(define-private (compute-expiry (tier uint))
  ;; Provisional: ~1 year (~52560 blocks at 10 min/block)
  ;; Standard:    ~2 years
  ;; Excellence:  ~3 years
  (if (is-eq tier TIER-PROVISIONAL)
    (+ stacks-block-height u52560)
    (if (is-eq tier TIER-STANDARD)
      (+ stacks-block-height u105120)
      (+ stacks-block-height u157680)
    )
  )
)

(define-private (quorum-for-panel (member-count uint))
  ;; Simple majority quorum: floor(n/2) + 1
  (+ (/ member-count u2) u1)
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

(define-public (add-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-admin new-admin)) ERR-ALREADY-EXISTS)
    (map-set admins { admin: new-admin } { active: true, added-at: stacks-block-height })
    (ok true)
  )
)

(define-public (remove-admin (admin principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq admin CONTRACT-OWNER)) ERR-INVALID-PARAMS)
    (map-set admins { admin: admin } { active: false, added-at: stacks-block-height })
    (ok true)
  )
)

(define-public (set-review-fee (new-fee uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> new-fee u0) ERR-INVALID-PARAMS)
    (var-set review-fee new-fee)
    (ok true)
  )
)

(define-public (set-accreditation-fee (new-fee uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> new-fee u0) ERR-INVALID-PARAMS)
    (var-set accreditation-fee new-fee)
    (ok true)
  )
)

(define-public (set-treasury (new-treasury principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set treasury new-treasury)
    (ok true)
  )
)

(define-public (pause-protocol)
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (var-set protocol-paused true)
    (ok true)
  )
)

(define-public (unpause-protocol)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set protocol-paused false)
    (ok true)
  )
)

;; ============================================================
;; ACCREDITOR MANAGEMENT
;; ============================================================

(define-public (register-accreditor
    (accreditor principal)
    (name (string-ascii 64))
    (expertise (string-ascii 64)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts! (is-none (map-get? accreditors { accreditor: accreditor })) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len expertise) u0) ERR-INVALID-PARAMS)
    (map-set accreditors
      { accreditor: accreditor }
      {
        name:         name,
        expertise:    expertise,
        active:       true,
        panels-count: u0,
        added-at:     stacks-block-height,
        added-by:     tx-sender
      }
    )
    (ok true)
  )
)

(define-public (deactivate-accreditor (accreditor principal))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((acc (unwrap! (map-get? accreditors { accreditor: accreditor }) ERR-NOT-FOUND)))
      (map-set accreditors
        { accreditor: accreditor }
        (merge acc { active: false })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; INSTITUTION MANAGEMENT
;; ============================================================

(define-public (register-institution (name (string-ascii 128)))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts! (is-none (map-get? institutions { institution-id: tx-sender })) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (map-set institutions
      { institution-id: tx-sender }
      {
        name:          name,
        accredited:    false,
        program-count: u0,
        registered-at: stacks-block-height,
        active:        true
      }
    )
    (ok true)
  )
)

(define-public (deactivate-institution (institution principal))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((inst (unwrap! (map-get? institutions { institution-id: institution }) ERR-NOT-FOUND)))
      (map-set institutions
        { institution-id: institution }
        (merge inst { active: false })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; PANEL MANAGEMENT
;; ============================================================

(define-public (create-panel
    (name (string-ascii 64))
    (discipline (string-ascii 64))
    (chair principal))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts! (is-accreditor chair) ERR-NOT-AUTHORIZED)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (let ((new-panel-id (+ (var-get panel-counter) u1)))
      (var-set panel-counter new-panel-id)
      (map-set panels
        { panel-id: new-panel-id }
        {
          name:              name,
          discipline:        discipline,
          chair:             chair,
          member-count:      u1,
          active:            true,
          created-at:        stacks-block-height,
          reviews-completed: u0
        }
      )
      ;; Add chair as first member
      (map-set panel-members
        { panel-id: new-panel-id, member: chair }
        { joined-at: stacks-block-height, active: true, votes-cast: u0 }
      )
      ;; Increment chair panel count
      (let ((acc (unwrap! (map-get? accreditors { accreditor: chair }) ERR-NOT-FOUND)))
        (map-set accreditors
          { accreditor: chair }
          (merge acc { panels-count: (+ (get panels-count acc) u1) })
        )
      )
      (ok new-panel-id)
    )
  )
)

(define-public (add-panel-member (panel-id uint) (member principal))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts! (or (is-admin tx-sender) (is-panel-chair tx-sender panel-id)) ERR-NOT-AUTHORIZED)
    (asserts! (is-accreditor member) ERR-NOT-AUTHORIZED)
    (let ((panel (unwrap! (map-get? panels { panel-id: panel-id }) ERR-NOT-FOUND)))
      (asserts! (get active panel) ERR-INVALID-STATUS)
      (asserts! (< (get member-count panel) MAX-PANEL-SIZE) ERR-PANEL-FULL)
      (asserts! (is-none (map-get? panel-members { panel-id: panel-id, member: member })) ERR-ALREADY-PANELIST)
      (map-set panel-members
        { panel-id: panel-id, member: member }
        { joined-at: stacks-block-height, active: true, votes-cast: u0 }
      )
      (map-set panels
        { panel-id: panel-id }
        (merge panel { member-count: (+ (get member-count panel) u1) })
      )
      (let ((acc (unwrap! (map-get? accreditors { accreditor: member }) ERR-NOT-FOUND)))
        (map-set accreditors
          { accreditor: member }
          (merge acc { panels-count: (+ (get panels-count acc) u1) })
        )
      )
      (ok true)
    )
  )
)

(define-public (remove-panel-member (panel-id uint) (member principal))
  (begin
    (asserts! (or (is-admin tx-sender) (is-panel-chair tx-sender panel-id)) ERR-NOT-AUTHORIZED)
    (let
      (
        (panel (unwrap! (map-get? panels { panel-id: panel-id }) ERR-NOT-FOUND))
        (pm    (unwrap! (map-get? panel-members { panel-id: panel-id, member: member }) ERR-NOT-FOUND))
      )
      ;; Cannot remove the chair via this function
      (asserts! (not (is-eq member (get chair panel))) ERR-INVALID-PARAMS)
      (asserts! (get active pm) ERR-INVALID-STATUS)
      (map-set panel-members
        { panel-id: panel-id, member: member }
        (merge pm { active: false })
      )
      (map-set panels
        { panel-id: panel-id }
        (merge panel { member-count: (- (get member-count panel) u1) })
      )
      (ok true)
    )
  )
)

(define-public (transfer-panel-chair (panel-id uint) (new-chair principal))
  (begin
    (asserts! (or (is-admin tx-sender) (is-panel-chair tx-sender panel-id)) ERR-NOT-AUTHORIZED)
    (asserts! (is-panel-member new-chair panel-id) ERR-NOT-PANEL-MEMBER)
    (let ((panel (unwrap! (map-get? panels { panel-id: panel-id }) ERR-NOT-FOUND)))
      (map-set panels
        { panel-id: panel-id }
        (merge panel { chair: new-chair })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; PROGRAM SUBMISSION
;; ============================================================

(define-public (submit-program
    (name (string-ascii 128))
    (discipline (string-ascii 64))
    (level (string-ascii 32))
    (description-hash (buff 32)))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts! (is-institution tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len discipline) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len level) u0) ERR-INVALID-PARAMS)
    ;; Collect submission fee
    (try! (stx-transfer? (var-get review-fee) tx-sender (var-get treasury)))
    (let
      (
        (new-program-id (+ (var-get program-counter) u1))
        (inst (unwrap! (map-get? institutions { institution-id: tx-sender }) ERR-NOT-FOUND))
      )
      (var-set program-counter new-program-id)
      (map-set programs
        { program-id: new-program-id }
        {
          institution:      tx-sender,
          name:             name,
          discipline:       discipline,
          level:            level,
          status:           STATUS-SUBMITTED,
          tier:             u0,
          panel-id:         u0,
          submitted-at:     stacks-block-height,
          reviewed-at:      u0,
          approved-at:      u0,
          expires-at:       u0,
          renewal-count:    u0,
          description-hash: description-hash
        }
      )
      (map-set institutions
        { institution-id: tx-sender }
        (merge inst { program-count: (+ (get program-count inst) u1) })
      )
      (map-set program-review-round { program-id: new-program-id } { round: u0 })
      (map-set program-milestone-count { program-id: new-program-id } { count: u0 })
      (ok new-program-id)
    )
  )
)

(define-public (update-program-document
    (program-id uint)
    (new-hash (buff 32)))
  (begin
    (let ((program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq tx-sender (get institution program)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status program) STATUS-DRAFT) ERR-INVALID-STATUS)
      (map-set programs
        { program-id: program-id }
        (merge program { description-hash: new-hash })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; REVIEW WORKFLOW
;; ============================================================

(define-public (assign-panel-to-program (program-id uint) (panel-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (let
      (
        (program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND))
        (panel   (unwrap! (map-get? panels { panel-id: panel-id }) ERR-NOT-FOUND))
      )
      (asserts! (is-eq (get status program) STATUS-SUBMITTED) ERR-INVALID-STATUS)
      (asserts! (get active panel) ERR-INVALID-STATUS)
      (asserts! (>= (get member-count panel) MIN-PANEL-SIZE) ERR-PANEL-FULL)
      (map-set programs
        { program-id: program-id }
        (merge program { panel-id: panel-id, status: STATUS-IN-REVIEW })
      )
      (ok true)
    )
  )
)

(define-public (open-review-session (program-id uint) (review-blocks uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (let
      (
        (program   (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND))
        (panel-id  (get panel-id program))
        (panel     (unwrap! (map-get? panels { panel-id: panel-id }) ERR-NOT-FOUND))
        (cur-round (get-review-round program-id))
        (new-round (+ cur-round u1))
        (blocks    (if (> review-blocks u0) review-blocks DEFAULT-REVIEW-BLOCKS))
        (quorum    (quorum-for-panel (get member-count panel)))
      )
      (asserts! (or (is-admin tx-sender) (is-panel-chair tx-sender panel-id)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status program) STATUS-IN-REVIEW) ERR-INVALID-STATUS)
      ;; Ensure no active (unfinalized) session exists
      (match (map-get? reviews { program-id: program-id, review-round: cur-round })
        prev-review (asserts! (get finalized prev-review) ERR-REVIEW-PERIOD-ACTIVE)
        true
      )
      (map-set reviews
        { program-id: program-id, review-round: new-round }
        {
          panel-id:        panel-id,
          opened-at:       stacks-block-height,
          closes-at:       (+ stacks-block-height blocks),
          vote-approve:    u0,
          vote-reject:     u0,
          vote-abstain:    u0,
          quorum-required: quorum,
          finalized:       false,
          outcome:         u0
        }
      )
      (map-set program-review-round { program-id: program-id } { round: new-round })
      (ok new-round)
    )
  )
)

(define-public (cast-review-vote
    (program-id uint)
    (vote uint)
    (rationale (string-ascii 256)))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts!
      (or (is-eq vote VOTE-APPROVE)
          (is-eq vote VOTE-REJECT)
          (is-eq vote VOTE-ABSTAIN))
      ERR-INVALID-PARAMS)
    (let
      (
        (program   (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND))
        (panel-id  (get panel-id program))
        (cur-round (get-review-round program-id))
        (review    (unwrap! (map-get? reviews { program-id: program-id, review-round: cur-round }) ERR-NOT-FOUND))
      )
      (asserts! (is-eq (get status program) STATUS-IN-REVIEW) ERR-INVALID-STATUS)
      (asserts! (is-panel-member tx-sender panel-id) ERR-NOT-PANEL-MEMBER)
      ;; Prevent submitting institution from voting (defensive guard)
      (asserts! (not (is-eq tx-sender (get institution program))) ERR-SELF-VOTE)
      (asserts! (not (get finalized review)) ERR-INVALID-STATUS)
      (asserts! (<= stacks-block-height (get closes-at review)) ERR-REVIEW-PERIOD-EXPIRED)
      (asserts!
        (is-none (map-get? review-votes
          { program-id: program-id, review-round: cur-round, reviewer: tx-sender }))
        ERR-ALREADY-VOTED)
      ;; Record the vote
      (map-set review-votes
        { program-id: program-id, review-round: cur-round, reviewer: tx-sender }
        { vote: vote, rationale: rationale, cast-at: stacks-block-height }
      )
      ;; Tally vote counts
      (map-set reviews
        { program-id: program-id, review-round: cur-round }
        (merge review {
          vote-approve: (if (is-eq vote VOTE-APPROVE)
                          (+ (get vote-approve review) u1)
                          (get vote-approve review)),
          vote-reject:  (if (is-eq vote VOTE-REJECT)
                          (+ (get vote-reject review) u1)
                          (get vote-reject review)),
          vote-abstain: (if (is-eq vote VOTE-ABSTAIN)
                          (+ (get vote-abstain review) u1)
                          (get vote-abstain review))
        })
      )
      ;; Update panelist vote count
      (let ((pm (unwrap! (map-get? panel-members { panel-id: panel-id, member: tx-sender }) ERR-NOT-FOUND)))
        (map-set panel-members
          { panel-id: panel-id, member: tx-sender }
          (merge pm { votes-cast: (+ (get votes-cast pm) u1) })
        )
      )
      (ok true)
    )
  )
)

(define-public (finalize-review (program-id uint) (accreditation-tier uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts!
      (or (is-eq accreditation-tier TIER-PROVISIONAL)
          (is-eq accreditation-tier TIER-STANDARD)
          (is-eq accreditation-tier TIER-EXCELLENCE))
      ERR-INVALID-PARAMS)
    (let
      (
        (program   (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND))
        (panel-id  (get panel-id program))
        (panel     (unwrap! (map-get? panels { panel-id: panel-id }) ERR-NOT-FOUND))
        (cur-round (get-review-round program-id))
        (review    (unwrap! (map-get? reviews { program-id: program-id, review-round: cur-round }) ERR-NOT-FOUND))
      )
      (asserts! (or (is-admin tx-sender) (is-panel-chair tx-sender panel-id)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status program) STATUS-IN-REVIEW) ERR-INVALID-STATUS)
      (asserts! (not (get finalized review)) ERR-INVALID-STATUS)
      ;; Voting period must have closed
      (asserts! (> stacks-block-height (get closes-at review)) ERR-REVIEW-PERIOD-ACTIVE)
      ;; Check quorum
      (let
        (
          (total-votes   (+ (+ (get vote-approve review) (get vote-reject review)) (get vote-abstain review)))
          (approve-votes (get vote-approve review))
          (reject-votes  (get vote-reject review))
          (quorum        (get quorum-required review))
        )
        (asserts! (>= total-votes quorum) ERR-QUORUM-NOT-MET)
        (let
          (
            (outcome    (if (> approve-votes reject-votes) STATUS-APPROVED STATUS-REJECTED))
            (new-expiry (if (is-eq outcome STATUS-APPROVED) (compute-expiry accreditation-tier) u0))
          )
          ;; Finalize the review record
          (map-set reviews
            { program-id: program-id, review-round: cur-round }
            (merge review { finalized: true, outcome: outcome })
          )
          ;; Update program record
          (map-set programs
            { program-id: program-id }
            (merge program {
              status:      outcome,
              tier:        (if (is-eq outcome STATUS-APPROVED) accreditation-tier (get tier program)),
              reviewed-at: stacks-block-height,
              approved-at: (if (is-eq outcome STATUS-APPROVED) stacks-block-height (get approved-at program)),
              expires-at:  new-expiry
            })
          )
          ;; Update panel reviews-completed
          (map-set panels
            { panel-id: panel-id }
            (merge panel { reviews-completed: (+ (get reviews-completed panel) u1) })
          )
          ;; Collect accreditation fee on approval
          (if (is-eq outcome STATUS-APPROVED)
            (try! (stx-transfer? (var-get accreditation-fee) (get institution program) (var-get treasury)))
            true
          )
          (ok outcome)
        )
      )
    )
  )
)

;; ============================================================
;; MILESTONE MANAGEMENT
;; ============================================================

(define-public (add-milestone
    (program-id uint)
    (title (string-ascii 128))
    (description-hash (buff 32))
    (due-block uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq (get status program) STATUS-APPROVED) ERR-PROGRAM-NOT-ACTIVE)
      (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
      (asserts! (> due-block stacks-block-height) ERR-INVALID-PARAMS)
      (let
        (
          (new-milestone-id (+ (var-get milestone-counter) u1))
          (cur-count        (get-milestone-count program-id))
        )
        (var-set milestone-counter new-milestone-id)
        (map-set milestones
          { milestone-id: new-milestone-id }
          {
            program-id:       program-id,
            title:            title,
            description-hash: description-hash,
            due-block:        due-block,
            status:           MILESTONE-PENDING,
            verified-by:      none,
            verified-at:      u0,
            evidence-hash:    none
          }
        )
        (map-set program-milestone-count
          { program-id: program-id }
          { count: (+ cur-count u1) }
        )
        (ok new-milestone-id)
      )
    )
  )
)

(define-public (submit-milestone-evidence
    (milestone-id uint)
    (evidence-hash (buff 32)))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (let
      (
        (ms      (unwrap! (map-get? milestones { milestone-id: milestone-id }) ERR-NOT-FOUND))
        (program (unwrap! (map-get? programs { program-id: (get program-id ms) }) ERR-NOT-FOUND))
      )
      (asserts! (is-eq tx-sender (get institution program)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status ms) MILESTONE-PENDING) ERR-MILESTONE-LOCKED)
      (asserts! (is-eq (get status program) STATUS-APPROVED) ERR-PROGRAM-NOT-ACTIVE)
      (map-set milestones
        { milestone-id: milestone-id }
        (merge ms { evidence-hash: (some evidence-hash) })
      )
      (ok true)
    )
  )
)

(define-public (verify-milestone (milestone-id uint) (achieved bool))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (let
      (
        (ms       (unwrap! (map-get? milestones { milestone-id: milestone-id }) ERR-NOT-FOUND))
        (program  (unwrap! (map-get? programs { program-id: (get program-id ms) }) ERR-NOT-FOUND))
        (panel-id (get panel-id program))
      )
      (asserts! (or (is-admin tx-sender) (is-panel-member tx-sender panel-id)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status ms) MILESTONE-PENDING) ERR-MILESTONE-LOCKED)
      (asserts! (is-some (get evidence-hash ms)) ERR-INVALID-PARAMS)
      (map-set milestones
        { milestone-id: milestone-id }
        (merge ms {
          status:      (if achieved MILESTONE-ACHIEVED MILESTONE-MISSED),
          verified-by: (some tx-sender),
          verified-at: stacks-block-height
        })
      )
      (ok true)
    )
  )
)

(define-public (waive-milestone (milestone-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((ms (unwrap! (map-get? milestones { milestone-id: milestone-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq (get status ms) MILESTONE-PENDING) ERR-MILESTONE-LOCKED)
      (map-set milestones
        { milestone-id: milestone-id }
        (merge ms {
          status:      MILESTONE-WAIVED,
          verified-by: (some tx-sender),
          verified-at: stacks-block-height
        })
      )
      (ok true)
    )
  )
)

(define-public (mark-milestone-missed (milestone-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((ms (unwrap! (map-get? milestones { milestone-id: milestone-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq (get status ms) MILESTONE-PENDING) ERR-MILESTONE-LOCKED)
      ;; Can only mark missed after the due-block has passed
      (asserts! (> stacks-block-height (get due-block ms)) ERR-INVALID-PARAMS)
      (map-set milestones
        { milestone-id: milestone-id }
        (merge ms {
          status:      MILESTONE-MISSED,
          verified-by: (some tx-sender),
          verified-at: stacks-block-height
        })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; ACCREDITATION LIFECYCLE
;; ============================================================

(define-public (suspend-program (program-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq (get status program) STATUS-APPROVED) ERR-INVALID-STATUS)
      (map-set programs
        { program-id: program-id }
        (merge program { status: STATUS-SUSPENDED })
      )
      (ok true)
    )
  )
)

(define-public (reinstate-program (program-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq (get status program) STATUS-SUSPENDED) ERR-INVALID-STATUS)
      ;; Only reinstate if accreditation has not yet expired
      (asserts! (> (get expires-at program) stacks-block-height) ERR-INVALID-STATUS)
      (map-set programs
        { program-id: program-id }
        (merge program { status: STATUS-APPROVED })
      )
      (ok true)
    )
  )
)

(define-public (revoke-accreditation (program-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let ((program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND)))
      (asserts!
        (or (is-eq (get status program) STATUS-APPROVED)
            (is-eq (get status program) STATUS-SUSPENDED))
        ERR-INVALID-STATUS)
      (map-set programs
        { program-id: program-id }
        (merge program { status: STATUS-REVOKED })
      )
      (ok true)
    )
  )
)

(define-public (initiate-renewal (program-id uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (let ((program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq tx-sender (get institution program)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status program) STATUS-APPROVED) ERR-INVALID-STATUS)
      ;; Ensure accreditation has not yet expired
      (asserts! (> (get expires-at program) stacks-block-height) ERR-INVALID-STATUS)
      (try! (stx-transfer? (var-get review-fee) tx-sender (var-get treasury)))
      (map-set programs
        { program-id: program-id }
        (merge program {
          status:        STATUS-IN-REVIEW,
          renewal-count: (+ (get renewal-count program) u1)
        })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; APPEAL PROCESS
;; ============================================================

(define-public (file-appeal
    (program-id uint)
    (grounds (string-ascii 512)))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-INVALID-STATUS)
    (let ((program (unwrap! (map-get? programs { program-id: program-id }) ERR-NOT-FOUND)))
      (asserts! (is-eq tx-sender (get institution program)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status program) STATUS-REJECTED) ERR-INVALID-STATUS)
      (asserts! (> (len grounds) u0) ERR-INVALID-PARAMS)
      ;; Only one active appeal per program
      (asserts! (is-none (map-get? program-appeal { program-id: program-id })) ERR-ALREADY-EXISTS)
      (let ((new-appeal-id (+ (var-get appeal-counter) u1)))
        (var-set appeal-counter new-appeal-id)
        (map-set appeals
          { appeal-id: new-appeal-id }
          {
            program-id:  program-id,
            appellant:   tx-sender,
            grounds:     grounds,
            filed-at:    stacks-block-height,
            resolved:    false,
            upheld:      false,
            resolved-by: none,
            resolved-at: u0
          }
        )
        (map-set program-appeal { program-id: program-id } { appeal-id: new-appeal-id })
        (ok new-appeal-id)
      )
    )
  )
)

(define-public (resolve-appeal (appeal-id uint) (upheld bool))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (let
      (
        (appeal  (unwrap! (map-get? appeals { appeal-id: appeal-id }) ERR-NOT-FOUND))
        (program (unwrap! (map-get? programs { program-id: (get program-id appeal) }) ERR-NOT-FOUND))
      )
      (asserts! (not (get resolved appeal)) ERR-INVALID-STATUS)
      (map-set appeals
        { appeal-id: appeal-id }
        (merge appeal {
          resolved:    true,
          upheld:      upheld,
          resolved-by: (some tx-sender),
          resolved-at: stacks-block-height
        })
      )
      ;; If upheld, return program to submitted state for a fresh review
      (if upheld
        (map-set programs
          { program-id: (get program-id appeal) }
          (merge program { status: STATUS-SUBMITTED })
        )
        true
      )
      ;; Clear the per-program appeal lock
      (map-delete program-appeal { program-id: (get program-id appeal) })
      (ok true)
    )
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

(define-read-only (get-program (program-id uint))
  (map-get? programs { program-id: program-id })
)

(define-read-only (get-panel (panel-id uint))
  (map-get? panels { panel-id: panel-id })
)

(define-read-only (get-panel-member (panel-id uint) (member principal))
  (map-get? panel-members { panel-id: panel-id, member: member })
)

(define-read-only (get-review (program-id uint) (round uint))
  (map-get? reviews { program-id: program-id, review-round: round })
)

(define-read-only (get-current-review (program-id uint))
  (let ((cur-round (get-review-round program-id)))
    (map-get? reviews { program-id: program-id, review-round: cur-round })
  )
)

(define-read-only (get-vote (program-id uint) (round uint) (reviewer principal))
  (map-get? review-votes { program-id: program-id, review-round: round, reviewer: reviewer })
)

(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id })
)

(define-read-only (get-accreditor (accreditor principal))
  (map-get? accreditors { accreditor: accreditor })
)

(define-read-only (get-institution (institution principal))
  (map-get? institutions { institution-id: institution })
)

(define-read-only (get-appeal (appeal-id uint))
  (map-get? appeals { appeal-id: appeal-id })
)

(define-read-only (get-program-appeal (program-id uint))
  (map-get? program-appeal { program-id: program-id })
)

(define-read-only (is-accreditation-valid (program-id uint))
  (match (map-get? programs { program-id: program-id })
    program (and
      (is-eq (get status program) STATUS-APPROVED)
      (> (get expires-at program) stacks-block-height)
    )
    false
  )
)

(define-read-only (get-program-milestone-count (program-id uint))
  (get-milestone-count program-id)
)

(define-read-only (get-review-round-number (program-id uint))
  (get-review-round program-id)
)

(define-read-only (get-protocol-stats)
  {
    total-programs:    (var-get program-counter),
    total-panels:      (var-get panel-counter),
    total-milestones:  (var-get milestone-counter),
    total-appeals:     (var-get appeal-counter),
    review-fee:        (var-get review-fee),
    accreditation-fee: (var-get accreditation-fee),
    paused:            (var-get protocol-paused),
    treasury:          (var-get treasury)
  }
)
