;; Pirouette - Choreography Ownership Protocol
;; Movement sequences, staging, and performance rights for dancers and directors

;; ============================================================
;; Constants
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-NOT-FOUND             (err u101))
(define-constant ERR-ALREADY-EXISTS        (err u102))
(define-constant ERR-INVALID-PARAMS        (err u103))
(define-constant ERR-ALREADY-REGISTERED   (err u104))
(define-constant ERR-NOT-REGISTERED        (err u105))
(define-constant ERR-LICENSE-EXPIRED       (err u106))
(define-constant ERR-ALREADY-LICENSED      (err u107))
(define-constant ERR-INSUFFICIENT-PAYMENT  (err u108))
(define-constant ERR-TRANSFER-FAILED       (err u109))
(define-constant ERR-SEQUENCE-LOCKED       (err u110))
(define-constant ERR-INVALID-STATUS        (err u111))
(define-constant ERR-SELF-OPERATION        (err u112))

;; Sequence status values
(define-constant STATUS-DRAFT       u0)
(define-constant STATUS-PUBLISHED   u1)
(define-constant STATUS-ARCHIVED    u2)
(define-constant STATUS-DISPUTED    u3)

;; License types
(define-constant LICENSE-PERSONAL    u0)  ;; non-commercial personal use
(define-constant LICENSE-STUDIO      u1)  ;; studio / teaching use
(define-constant LICENSE-COMMERCIAL  u2)  ;; commercial performance
(define-constant LICENSE-EXCLUSIVE   u3)  ;; exclusive rights transfer

;; Role identifiers
(define-constant ROLE-DANCER    u0)
(define-constant ROLE-DIRECTOR  u1)
(define-constant ROLE-COMPANY   u2)

;; ============================================================
;; Data Variables
;; ============================================================

(define-data-var sequence-nonce   uint u0)
(define-data-var license-nonce    uint u0)
(define-data-var platform-fee-bp  uint u250)   ;; 2.5% in basis points
(define-data-var treasury         principal CONTRACT-OWNER)

;; ============================================================
;; Data Maps
;; ============================================================

;; Registered participants (dancers, directors, companies)
(define-map participants
  { address: principal }
  {
    display-name:    (string-ascii 64),
    role:            uint,
    bio-hash:        (buff 32),       ;; SHA-256 of off-chain bio/portfolio
    registered-at:  uint,
    active:          bool,
    sequences-owned: uint,
    total-earned:    uint
  }
)

;; Choreography movement sequences
(define-map sequences
  { sequence-id: uint }
  {
    owner:           principal,
    title:           (string-ascii 128),
    description:     (string-ascii 256),
    content-hash:    (buff 32),       ;; SHA-256 of the full choreography document
    genre:           (string-ascii 32),
    duration-secs:   uint,
    difficulty:      uint,            ;; 1-5 scale
    status:          uint,
    created-at:      uint,
    updated-at:      uint,
    license-fee-personal:   uint,     ;; in micro-STX
    license-fee-studio:     uint,
    license-fee-commercial: uint,
    license-fee-exclusive:  uint,
    coauthors:       (list 5 principal),
    coauthor-shares: (list 5 uint),   ;; basis points, must sum to <= 5000 (50%)
    total-licenses:  uint,
    total-revenue:   uint,
    locked:          bool             ;; locked after exclusive license granted
  }
)

;; Sequence index by owner
(define-map owner-sequences
  { owner: principal, index: uint }
  { sequence-id: uint }
)

;; License grants
(define-map licenses
  { license-id: uint }
  {
    sequence-id:   uint,
    licensee:      principal,
    license-type:  uint,
    granted-at:    uint,
    expires-at:    uint,             ;; 0 = perpetual
    fee-paid:      uint,
    performance-limit: uint,         ;; 0 = unlimited
    performances-used: uint,
    territory:     (string-ascii 64),
    active:        bool
  }
)

;; Quick lookup: does a principal hold a valid license for a sequence?
(define-map licensee-index
  { sequence-id: uint, licensee: principal }
  { license-id: uint }
)

;; Staging events - scheduled performances
(define-map staging-events
  { event-id: uint }
  {
    sequence-id:    uint,
    organizer:      principal,
    venue:          (string-ascii 128),
    event-date:     uint,            ;; block height approximation
    ticket-price:   uint,            ;; micro-STX, 0 for free
    max-performers: uint,
    confirmed:      bool,
    royalty-paid:   bool,
    notes:          (string-ascii 256)
  }
)

(define-data-var event-nonce uint u0)

;; Collaboration requests
(define-map collab-requests
  { request-id: uint }
  {
    sequence-id:  uint,
    requestor:    principal,
    message:      (string-ascii 256),
    proposed-share-bp: uint,
    status:       uint,              ;; 0=pending 1=accepted 2=rejected
    created-at:   uint
  }
)

(define-data-var collab-nonce uint u0)

;; Dispute records
(define-map disputes
  { dispute-id: uint }
  {
    sequence-id:   uint,
    complainant:   principal,
    respondent:    principal,
    reason:        (string-ascii 256),
    evidence-hash: (buff 32),
    status:        uint,             ;; 0=open 1=resolved 2=dismissed
    created-at:    uint,
    resolved-at:   uint
  }
)

(define-data-var dispute-nonce uint u0)

;; ============================================================
;; Private Helpers
;; ============================================================

(define-private (is-participant (addr principal))
  (match (map-get? participants { address: addr })
    entry (get active entry)
    false
  )
)

(define-private (is-sequence-owner (sequence-id uint) (caller principal))
  (match (map-get? sequences { sequence-id: sequence-id })
    seq (is-eq (get owner seq) caller)
    false
  )
)

(define-private (sum-list-5 (lst (list 5 uint)))
  (fold + lst u0)
)

(define-private (bp-valid (shares (list 5 uint)))
  (<= (sum-list-5 shares) u5000)
)

(define-private (calc-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-bp)) u10000)
)

;; Distribute royalties to owner (and coauthors if any)
(define-private (distribute-royalties (sequence-id uint) (gross-royalty uint))
  (match (map-get? sequences { sequence-id: sequence-id })
    seq
      (let
        (
          (coauthor-total-bp (sum-list-5 (get coauthor-shares seq)))
          (coauthor-total    (/ (* gross-royalty coauthor-total-bp) u10000))
          (owner-royalty     (- gross-royalty coauthor-total))
        )
        (try! (as-contract (stx-transfer? owner-royalty tx-sender (get owner seq))))
        (match (map-get? participants { address: (get owner seq) })
          p (map-set participants { address: (get owner seq) }
              (merge p { total-earned: (+ (get total-earned p) owner-royalty) }))
          true
        )
        (ok owner-royalty)
      )
    ERR-NOT-FOUND
  )
)

;; ============================================================
;; Participant Management
;; ============================================================

;; Register as a participant on the platform
(define-public (register-participant
    (display-name (string-ascii 64))
    (role uint)
    (bio-hash (buff 32)))
  (begin
    (asserts! (is-none (map-get? participants { address: tx-sender })) ERR-ALREADY-REGISTERED)
    (asserts! (<= role ROLE-COMPANY) ERR-INVALID-PARAMS)
    (asserts! (> (len display-name) u0) ERR-INVALID-PARAMS)
    (map-set participants
      { address: tx-sender }
      {
        display-name:    display-name,
        role:            role,
        bio-hash:        bio-hash,
        registered-at:  stacks-block-height,
        active:          true,
        sequences-owned: u0,
        total-earned:    u0
      }
    )
    (ok true)
  )
)

;; Update participant profile
(define-public (update-participant
    (display-name (string-ascii 64))
    (bio-hash (buff 32)))
  (let ((p (unwrap! (map-get? participants { address: tx-sender }) ERR-NOT-REGISTERED)))
    (asserts! (get active p) ERR-NOT-AUTHORIZED)
    (asserts! (> (len display-name) u0) ERR-INVALID-PARAMS)
    (map-set participants
      { address: tx-sender }
      (merge p { display-name: display-name, bio-hash: bio-hash })
    )
    (ok true)
  )
)

;; Deactivate own account
(define-public (deactivate-account)
  (let ((p (unwrap! (map-get? participants { address: tx-sender }) ERR-NOT-REGISTERED)))
    (map-set participants { address: tx-sender } (merge p { active: false }))
    (ok true)
  )
)

;; ============================================================
;; Sequence (Choreography) Management
;; ============================================================

;; Register a new choreography sequence
(define-public (register-sequence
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
  (let
    (
      (seq-id (+ (var-get sequence-nonce) u1))
      (p      (unwrap! (map-get? participants { address: tx-sender }) ERR-NOT-REGISTERED))
    )
    (asserts! (get active p) ERR-NOT-AUTHORIZED)
    (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
    (asserts! (> duration-secs u0) ERR-INVALID-PARAMS)
    (asserts! (and (>= difficulty u1) (<= difficulty u5)) ERR-INVALID-PARAMS)
    (asserts! (is-eq (len coauthors) (len coauthor-shares)) ERR-INVALID-PARAMS)
    (asserts! (bp-valid coauthor-shares) ERR-INVALID-PARAMS)
    ;; Owner cannot be listed as coauthor
    (asserts! (is-none (index-of coauthors tx-sender)) ERR-SELF-OPERATION)

    (var-set sequence-nonce seq-id)

    (map-set sequences
      { sequence-id: seq-id }
      {
        owner:                  tx-sender,
        title:                  title,
        description:            description,
        content-hash:           content-hash,
        genre:                  genre,
        duration-secs:          duration-secs,
        difficulty:             difficulty,
        status:                 STATUS-DRAFT,
        created-at:             stacks-block-height,
        updated-at:             stacks-block-height,
        license-fee-personal:   fee-personal,
        license-fee-studio:     fee-studio,
        license-fee-commercial: fee-commercial,
        license-fee-exclusive:  fee-exclusive,
        coauthors:              coauthors,
        coauthor-shares:        coauthor-shares,
        total-licenses:         u0,
        total-revenue:          u0,
        locked:                 false
      }
    )

    ;; Index the sequence under the owner
    (map-set owner-sequences
      { owner: tx-sender, index: (get sequences-owned p) }
      { sequence-id: seq-id }
    )
    (map-set participants
      { address: tx-sender }
      (merge p { sequences-owned: (+ (get sequences-owned p) u1) })
    )

    (ok seq-id)
  )
)

;; Publish a draft sequence (makes it publicly discoverable)
(define-public (publish-sequence (sequence-id uint))
  (let ((seq (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status seq) STATUS-DRAFT) ERR-INVALID-STATUS)
    (map-set sequences { sequence-id: sequence-id }
      (merge seq { status: STATUS-PUBLISHED, updated-at: stacks-block-height })
    )
    (ok true)
  )
)

;; Archive a published sequence (stops new licenses)
(define-public (archive-sequence (sequence-id uint))
  (let ((seq (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status seq) STATUS-ARCHIVED)) ERR-INVALID-STATUS)
    (map-set sequences { sequence-id: sequence-id }
      (merge seq { status: STATUS-ARCHIVED, updated-at: stacks-block-height })
    )
    (ok true)
  )
)

;; Update sequence metadata (owner only, cannot change content-hash once published)
(define-public (update-sequence-metadata
    (sequence-id  uint)
    (title        (string-ascii 128))
    (description  (string-ascii 256))
    (genre        (string-ascii 32))
    (difficulty   uint))
  (let ((seq (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get locked seq)) ERR-SEQUENCE-LOCKED)
    (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
    (asserts! (and (>= difficulty u1) (<= difficulty u5)) ERR-INVALID-PARAMS)
    (map-set sequences { sequence-id: sequence-id }
      (merge seq {
        title:       title,
        description: description,
        genre:       genre,
        difficulty:  difficulty,
        updated-at:  stacks-block-height
      })
    )
    (ok true)
  )
)

;; Update license fees
(define-public (update-license-fees
    (sequence-id     uint)
    (fee-personal    uint)
    (fee-studio      uint)
    (fee-commercial  uint)
    (fee-exclusive   uint))
  (let ((seq (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get locked seq)) ERR-SEQUENCE-LOCKED)
    (map-set sequences { sequence-id: sequence-id }
      (merge seq {
        license-fee-personal:   fee-personal,
        license-fee-studio:     fee-studio,
        license-fee-commercial: fee-commercial,
        license-fee-exclusive:  fee-exclusive,
        updated-at:             stacks-block-height
      })
    )
    (ok true)
  )
)

;; Transfer ownership of a sequence to another registered participant
(define-public (transfer-sequence
    (sequence-id uint)
    (new-owner   principal))
  (let
    (
      (seq     (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND))
      (new-p   (unwrap! (map-get? participants { address: new-owner }) ERR-NOT-REGISTERED))
      (old-p   (unwrap! (map-get? participants { address: tx-sender }) ERR-NOT-REGISTERED))
    )
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get locked seq)) ERR-SEQUENCE-LOCKED)
    (asserts! (not (is-eq tx-sender new-owner)) ERR-SELF-OPERATION)
    (asserts! (get active new-p) ERR-NOT-AUTHORIZED)

    ;; Index under new owner
    (map-set owner-sequences
      { owner: new-owner, index: (get sequences-owned new-p) }
      { sequence-id: sequence-id }
    )
    (map-set participants { address: new-owner }
      (merge new-p { sequences-owned: (+ (get sequences-owned new-p) u1) })
    )

    (map-set sequences { sequence-id: sequence-id }
      (merge seq { owner: new-owner, updated-at: stacks-block-height })
    )
    (ok true)
  )
)

;; ============================================================
;; Licensing
;; ============================================================

;; Grant a license for a sequence (payment in STX)
(define-public (acquire-license
    (sequence-id       uint)
    (license-type      uint)
    (expires-at        uint)          ;; block height, 0 = perpetual
    (performance-limit uint)          ;; 0 = unlimited
    (territory         (string-ascii 64)))
  (let
    (
      (seq        (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND))
      (license-id (+ (var-get license-nonce) u1))
      (fee
        (if (is-eq license-type LICENSE-PERSONAL)   (get license-fee-personal seq)
        (if (is-eq license-type LICENSE-STUDIO)     (get license-fee-studio seq)
        (if (is-eq license-type LICENSE-COMMERCIAL) (get license-fee-commercial seq)
                                                    (get license-fee-exclusive seq))))
      )
      (platform-cut (calc-platform-fee fee))
      (royalty      (- fee platform-cut))
    )
    (asserts! (is-participant tx-sender) ERR-NOT-REGISTERED)
    (asserts! (is-eq (get status seq) STATUS-PUBLISHED) ERR-INVALID-STATUS)
    (asserts! (not (get locked seq)) ERR-SEQUENCE-LOCKED)
    (asserts! (<= license-type LICENSE-EXCLUSIVE) ERR-INVALID-PARAMS)
    ;; Licensee cannot be the owner
    (asserts! (not (is-eq tx-sender (get owner seq))) ERR-SELF-OPERATION)
    ;; No duplicate active license
    (asserts! (is-none (map-get? licensee-index { sequence-id: sequence-id, licensee: tx-sender })) ERR-ALREADY-LICENSED)

    ;; Collect payment
    (if (> fee u0)
      (begin
        (try! (stx-transfer? platform-cut tx-sender (var-get treasury)))
        (try! (stx-transfer? royalty tx-sender (as-contract tx-sender)))
        (try! (distribute-royalties sequence-id royalty))
      )
      u0
    )

    (var-set license-nonce license-id)

    (map-set licenses
      { license-id: license-id }
      {
        sequence-id:        sequence-id,
        licensee:           tx-sender,
        license-type:       license-type,
        granted-at:         stacks-block-height,
        expires-at:         expires-at,
        fee-paid:           fee,
        performance-limit:  performance-limit,
        performances-used:  u0,
        territory:          territory,
        active:             true
      }
    )
    (map-set licensee-index
      { sequence-id: sequence-id, licensee: tx-sender }
      { license-id: license-id }
    )

    ;; Update sequence stats and lock if exclusive
    (map-set sequences { sequence-id: sequence-id }
      (merge seq {
        total-licenses: (+ (get total-licenses seq) u1),
        total-revenue:  (+ (get total-revenue seq) fee),
        locked: (or (get locked seq) (is-eq license-type LICENSE-EXCLUSIVE))
      })
    )

    (ok license-id)
  )
)

;; Record a performance against a license
(define-public (record-performance (license-id uint))
  (let ((lic (unwrap! (map-get? licenses { license-id: license-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq (get licensee lic) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get active lic) ERR-LICENSE-EXPIRED)
    ;; Check expiry (0 = perpetual)
    (asserts!
      (or (is-eq (get expires-at lic) u0)
          (<= stacks-block-height (get expires-at lic)))
      ERR-LICENSE-EXPIRED
    )
    ;; Check performance limit (0 = unlimited)
    (asserts!
      (or (is-eq (get performance-limit lic) u0)
          (< (get performances-used lic) (get performance-limit lic)))
      ERR-LICENSE-EXPIRED
    )
    (map-set licenses { license-id: license-id }
      (merge lic { performances-used: (+ (get performances-used lic) u1) })
    )
    (ok true)
  )
)

;; Revoke a license (owner only, e.g., in case of terms violation)
(define-public (revoke-license (license-id uint))
  (let
    (
      (lic (unwrap! (map-get? licenses { license-id: license-id }) ERR-NOT-FOUND))
      (seq (unwrap! (map-get? sequences { sequence-id: (get sequence-id lic) }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get active lic) ERR-LICENSE-EXPIRED)
    (map-set licenses { license-id: license-id }
      (merge lic { active: false })
    )
    (map-delete licensee-index
      { sequence-id: (get sequence-id lic), licensee: (get licensee lic) }
    )
    (ok true)
  )
)

;; ============================================================
;; Staging Events
;; ============================================================

;; Create a staging event (requires a valid license)
(define-public (create-staging-event
    (sequence-id    uint)
    (venue          (string-ascii 128))
    (event-date     uint)
    (ticket-price   uint)
    (max-performers uint)
    (notes          (string-ascii 256)))
  (let
    (
      (event-id (+ (var-get event-nonce) u1))
      (lic-idx  (unwrap! (map-get? licensee-index { sequence-id: sequence-id, licensee: tx-sender }) ERR-NOT-AUTHORIZED))
      (lic      (unwrap! (map-get? licenses { license-id: (get license-id lic-idx) }) ERR-NOT-FOUND))
    )
    (asserts! (is-participant tx-sender) ERR-NOT-REGISTERED)
    (asserts! (get active lic) ERR-LICENSE-EXPIRED)
    (asserts!
      (or (is-eq (get expires-at lic) u0)
          (<= stacks-block-height (get expires-at lic)))
      ERR-LICENSE-EXPIRED
    )
    (asserts! (> (len venue) u0) ERR-INVALID-PARAMS)
    (asserts! (> event-date stacks-block-height) ERR-INVALID-PARAMS)

    (var-set event-nonce event-id)

    (map-set staging-events
      { event-id: event-id }
      {
        sequence-id:    sequence-id,
        organizer:      tx-sender,
        venue:          venue,
        event-date:     event-date,
        ticket-price:   ticket-price,
        max-performers: max-performers,
        confirmed:      false,
        royalty-paid:   false,
        notes:          notes
      }
    )
    (ok event-id)
  )
)

;; Confirm a staging event and optionally pay an additional per-event royalty
(define-public (confirm-staging-event (event-id uint) (additional-royalty uint))
  (let
    (
      (ev  (unwrap! (map-get? staging-events { event-id: event-id }) ERR-NOT-FOUND))
      (seq (unwrap! (map-get? sequences { sequence-id: (get sequence-id ev) }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get organizer ev) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get confirmed ev)) ERR-INVALID-STATUS)

    (if (> additional-royalty u0)
      (let
        (
          (platform-cut (calc-platform-fee additional-royalty))
          (royalty      (- additional-royalty platform-cut))
        )
        (begin
          (try! (stx-transfer? platform-cut tx-sender (var-get treasury)))
          (try! (stx-transfer? royalty tx-sender (as-contract tx-sender)))
          (try! (distribute-royalties (get sequence-id ev) royalty))
          true
        )
      )
      true
    )

    (map-set staging-events { event-id: event-id }
      (merge ev {
        confirmed:    true,
        royalty-paid: (> additional-royalty u0)
      })
    )
    (ok true)
  )
)

;; ============================================================
;; Collaboration Requests
;; ============================================================

;; Request to be added as a coauthor on a sequence
(define-public (request-collaboration
    (sequence-id        uint)
    (message            (string-ascii 256))
    (proposed-share-bp  uint))
  (let
    (
      (seq    (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND))
      (req-id (+ (var-get collab-nonce) u1))
    )
    (asserts! (is-participant tx-sender) ERR-NOT-REGISTERED)
    (asserts! (not (is-eq tx-sender (get owner seq))) ERR-SELF-OPERATION)
    (asserts! (<= proposed-share-bp u5000) ERR-INVALID-PARAMS)
    (asserts! (not (get locked seq)) ERR-SEQUENCE-LOCKED)

    (var-set collab-nonce req-id)
    (map-set collab-requests
      { request-id: req-id }
      {
        sequence-id:        sequence-id,
        requestor:          tx-sender,
        message:            message,
        proposed-share-bp:  proposed-share-bp,
        status:             u0,
        created-at:         stacks-block-height
      }
    )
    (ok req-id)
  )
)

;; Accept a collaboration request (owner only)
(define-public (accept-collaboration (request-id uint))
  (let
    (
      (req (unwrap! (map-get? collab-requests { request-id: request-id }) ERR-NOT-FOUND))
      (seq (unwrap! (map-get? sequences { sequence-id: (get sequence-id req) }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status req) u0) ERR-INVALID-STATUS)
    (asserts! (not (get locked seq)) ERR-SEQUENCE-LOCKED)
    ;; Validate that adding share stays within 50% coauthor cap
    (asserts!
      (<= (+ (sum-list-5 (get coauthor-shares seq)) (get proposed-share-bp req)) u5000)
      ERR-INVALID-PARAMS
    )
    (map-set collab-requests { request-id: request-id }
      (merge req { status: u1 })
    )
    (ok true)
  )
)

;; Reject a collaboration request (owner only)
(define-public (reject-collaboration (request-id uint))
  (let
    (
      (req (unwrap! (map-get? collab-requests { request-id: request-id }) ERR-NOT-FOUND))
      (seq (unwrap! (map-get? sequences { sequence-id: (get sequence-id req) }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner seq) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status req) u0) ERR-INVALID-STATUS)
    (map-set collab-requests { request-id: request-id }
      (merge req { status: u2 })
    )
    (ok true)
  )
)

;; ============================================================
;; Dispute Resolution
;; ============================================================

;; File a dispute against a sequence (e.g., plagiarism claim)
(define-public (file-dispute
    (sequence-id    uint)
    (reason         (string-ascii 256))
    (evidence-hash  (buff 32)))
  (let
    (
      (seq        (unwrap! (map-get? sequences { sequence-id: sequence-id }) ERR-NOT-FOUND))
      (dispute-id (+ (var-get dispute-nonce) u1))
    )
    (asserts! (is-participant tx-sender) ERR-NOT-REGISTERED)
    (asserts! (not (is-eq tx-sender (get owner seq))) ERR-SELF-OPERATION)
    (asserts! (not (is-eq (get status seq) STATUS-ARCHIVED)) ERR-INVALID-STATUS)

    (var-set dispute-nonce dispute-id)
    (map-set disputes
      { dispute-id: dispute-id }
      {
        sequence-id:   sequence-id,
        complainant:   tx-sender,
        respondent:    (get owner seq),
        reason:        reason,
        evidence-hash: evidence-hash,
        status:        u0,
        created-at:    stacks-block-height,
        resolved-at:   u0
      }
    )
    ;; Flag the sequence as disputed
    (map-set sequences { sequence-id: sequence-id }
      (merge seq { status: STATUS-DISPUTED, updated-at: stacks-block-height })
    )
    (ok dispute-id)
  )
)

;; Resolve a dispute (contract owner / admin only)
(define-public (resolve-dispute
    (dispute-id       uint)
    (resolution       uint)           ;; 1=resolved, 2=dismissed
    (restore-published bool))
  (let ((d (unwrap! (map-get? disputes { dispute-id: dispute-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status d) u0) ERR-INVALID-STATUS)
    (asserts! (or (is-eq resolution u1) (is-eq resolution u2)) ERR-INVALID-PARAMS)

    (map-set disputes { dispute-id: dispute-id }
      (merge d { status: resolution, resolved-at: stacks-block-height })
    )
    ;; Optionally restore sequence to published state after resolution
    (if restore-published
      (match (map-get? sequences { sequence-id: (get sequence-id d) })
        seq (map-set sequences { sequence-id: (get sequence-id d) }
              (merge seq { status: STATUS-PUBLISHED, updated-at: stacks-block-height }))
        false
      )
      false
    )
    (ok true)
  )
)

;; ============================================================
;; Admin Functions
;; ============================================================

;; Update the platform fee (contract owner only, max 10%)
(define-public (set-platform-fee (new-fee-bp uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee-bp u1000) ERR-INVALID-PARAMS)
    (var-set platform-fee-bp new-fee-bp)
    (ok true)
  )
)

;; Update treasury address
(define-public (set-treasury (new-treasury principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set treasury new-treasury)
    (ok true)
  )
)

;; ============================================================
;; Read-Only Functions
;; ============================================================

(define-read-only (get-participant (addr principal))
  (map-get? participants { address: addr })
)

(define-read-only (get-sequence (sequence-id uint))
  (map-get? sequences { sequence-id: sequence-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-license-for-licensee (sequence-id uint) (licensee principal))
  (match (map-get? licensee-index { sequence-id: sequence-id, licensee: licensee })
    idx (map-get? licenses { license-id: (get license-id idx) })
    none
  )
)

(define-read-only (get-staging-event (event-id uint))
  (map-get? staging-events { event-id: event-id })
)

(define-read-only (get-collab-request (request-id uint))
  (map-get? collab-requests { request-id: request-id })
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-owner-sequence-at (owner principal) (index uint))
  (map-get? owner-sequences { owner: owner, index: index })
)

(define-read-only (get-sequence-nonce)
  (var-get sequence-nonce)
)

(define-read-only (get-license-nonce)
  (var-get license-nonce)
)

(define-read-only (get-event-nonce)
  (var-get event-nonce)
)

(define-read-only (get-platform-fee-bp)
  (var-get platform-fee-bp)
)

(define-read-only (get-treasury)
  (var-get treasury)
)

;; Check whether a specific license is currently valid
(define-read-only (is-license-valid (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    lic
      (and
        (get active lic)
        (or
          (is-eq (get expires-at lic) u0)
          (<= stacks-block-height (get expires-at lic))
        )
        (or
          (is-eq (get performance-limit lic) u0)
          (< (get performances-used lic) (get performance-limit lic))
        )
      )
    false
  )
)

;; Compute the fee for a given sequence and license type
(define-read-only (quote-license-fee (sequence-id uint) (license-type uint))
  (match (map-get? sequences { sequence-id: sequence-id })
    seq
      (ok
        (if (is-eq license-type LICENSE-PERSONAL)   (get license-fee-personal seq)
        (if (is-eq license-type LICENSE-STUDIO)     (get license-fee-studio seq)
        (if (is-eq license-type LICENSE-COMMERCIAL) (get license-fee-commercial seq)
                                                    (get license-fee-exclusive seq))))
      )
    ERR-NOT-FOUND
  )
)
