;; Progress Photo Verifier Contract
;; Automated construction progress verification using imagery and milestone payments

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_NOT_VERIFIED (err u105))
(define-constant ERR_ALREADY_PAID (err u106))

;; Data variables
(define-data-var project-count uint u0)
(define-data-var milestone-count uint u0)
(define-data-var submission-count uint u0)

;; Contract owner
(define-constant contract-admin tx-sender)

;; Project definition
(define-map projects
  { project-id: uint }
  {
    owner: principal,
    contractor: principal,
    name: (string-ascii 100),
    total-value: uint,
    is-active: bool,
    created-at: uint
  }
)

;; Milestones within projects
(define-map milestones
  { milestone-id: uint }
  {
    project-id: uint,
    description: (string-ascii 200),
    payment-amount: uint,
    completion-percentage: uint,
    is-verified: bool,
    is-paid: bool,
    verified-at: (optional uint)
  }
)

;; Progress submissions (imagery metadata)
(define-map progress-submissions
  { submission-id: uint }
  {
    milestone-id: uint,
    submitter: principal,
    image-hash: (string-ascii 64),
    cv-score: uint,
    submitted-at: uint,
    notes: (string-ascii 300)
  }
)

;; Payment escrow per milestone
(define-map escrow
  { milestone-id: uint }
  {
    amount: uint,
    released: bool
  }
)

;; Oracle/verifier registry (simplified)
(define-map verifiers
  { verifier: principal }
  { authorized: bool }
)

;; Read-only functions
(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id })
)

(define-read-only (get-submission (submission-id uint))
  (map-get? progress-submissions { submission-id: submission-id })
)

(define-read-only (get-escrow (milestone-id uint))
  (map-get? escrow { milestone-id: milestone-id })
)

(define-read-only (get-project-count) (ok (var-get project-count)))
(define-read-only (get-milestone-count) (ok (var-get milestone-count)))
(define-read-only (get-submission-count) (ok (var-get submission-count)))

(define-read-only (is-verifier (addr principal))
  (default-to false (get authorized (map-get? verifiers { verifier: addr })))
)

;; Public functions

;; Register a construction project
(define-public (register-project
  (contractor principal)
  (name (string-ascii 100))
  (total-value uint)
)
  (let ((new-id (+ (var-get project-count) u1)))
    (asserts! (> total-value u0) ERR_INVALID)
    (map-set projects { project-id: new-id }
      { owner: tx-sender,
        contractor: contractor,
        name: name,
        total-value: total-value,
        is-active: true,
        created-at: stacks-block-height })
    (var-set project-count new-id)
    (ok new-id)
  )
)

;; Create a milestone
(define-public (create-milestone
  (project-id uint)
  (description (string-ascii 200))
  (payment-amount uint)
  (completion-percentage uint)
)
  (let ((proj (unwrap! (get-project project-id) ERR_NOT_FOUND))
        (new-m-id (+ (var-get milestone-count) u1)))
    (asserts! (is-eq tx-sender (get owner proj)) ERR_UNAUTHORIZED)
    (asserts! (> payment-amount u0) ERR_INVALID)
    (asserts! (<= completion-percentage u100) ERR_INVALID)
    (map-set milestones { milestone-id: new-m-id }
      { project-id: project-id,
        description: description,
        payment-amount: payment-amount,
        completion-percentage: completion-percentage,
        is-verified: false,
        is-paid: false,
        verified-at: none })
    (map-set escrow { milestone-id: new-m-id }
      { amount: u0, released: false })
    (var-set milestone-count new-m-id)
    (ok new-m-id)
  )
)

;; Submit progress (imagery metadata)
(define-public (submit-progress
  (milestone-id uint)
  (image-hash (string-ascii 64))
  (cv-score uint)
  (notes (string-ascii 300))
)
  (let ((m (unwrap! (get-milestone milestone-id) ERR_NOT_FOUND))
        (proj (unwrap! (get-project (get project-id m)) ERR_NOT_FOUND))
        (new-sub-id (+ (var-get submission-count) u1)))
    (asserts! (is-eq tx-sender (get contractor proj)) ERR_UNAUTHORIZED)
    (asserts! (not (get is-verified m)) ERR_INVALID)
    (asserts! (<= cv-score u100) ERR_INVALID)
    (map-set progress-submissions { submission-id: new-sub-id }
      { milestone-id: milestone-id,
        submitter: tx-sender,
        image-hash: image-hash,
        cv-score: cv-score,
        submitted-at: stacks-block-height,
        notes: notes })
    (var-set submission-count new-sub-id)
    (ok new-sub-id)
  )
)

;; Deposit funds to escrow for milestone
(define-public (deposit-escrow (milestone-id uint) (amount uint))
  (let ((m (unwrap! (get-milestone milestone-id) ERR_NOT_FOUND))
        (proj (unwrap! (get-project (get project-id m)) ERR_NOT_FOUND))
        (esc (unwrap! (get-escrow milestone-id) ERR_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get owner proj)) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID)
    (asserts! (not (get released esc)) ERR_ALREADY_PAID)
    (unwrap! (stx-transfer? amount tx-sender (as-contract tx-sender)) ERR_INSUFFICIENT_FUNDS)
    (map-set escrow { milestone-id: milestone-id }
      (merge esc { amount: (+ (get amount esc) amount) }))
    (ok true)
  )
)

;; Verify milestone completion (by oracle/verifier)
(define-public (verify-milestone (milestone-id uint) (approved bool))
  (let ((m (unwrap! (get-milestone milestone-id) ERR_NOT_FOUND)))
    (asserts! (is-verifier tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (get is-verified m)) ERR_INVALID)
    (if approved
      (map-set milestones { milestone-id: milestone-id }
        (merge m { is-verified: true, verified-at: (some stacks-block-height) }))
      (map-set milestones { milestone-id: milestone-id } m)
    )
    (ok approved)
  )
)

;; Release payment to contractor
(define-public (release-payment (milestone-id uint))
  (let ((m (unwrap! (get-milestone milestone-id) ERR_NOT_FOUND))
        (proj (unwrap! (get-project (get project-id m)) ERR_NOT_FOUND))
        (esc (unwrap! (get-escrow milestone-id) ERR_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get owner proj)) ERR_UNAUTHORIZED)
    (asserts! (get is-verified m) ERR_NOT_VERIFIED)
    (asserts! (not (get is-paid m)) ERR_ALREADY_PAID)
    (asserts! (not (get released esc)) ERR_ALREADY_PAID)
    (asserts! (>= (get amount esc) (get payment-amount m)) ERR_INSUFFICIENT_FUNDS)
    (unwrap! (as-contract (stx-transfer? (get payment-amount m) tx-sender (get contractor proj))) ERR_INSUFFICIENT_FUNDS)
    (map-set milestones { milestone-id: milestone-id }
      (merge m { is-paid: true }))
    (map-set escrow { milestone-id: milestone-id }
      (merge esc { amount: (- (get amount esc) (get payment-amount m)), released: true }))
    (ok true)
  )
)

;; Add verifier (by admin)
(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-admin) ERR_UNAUTHORIZED)
    (map-set verifiers { verifier: verifier } { authorized: true })
    (ok true)
  )
)

;; Remove verifier
(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-admin) ERR_UNAUTHORIZED)
    (map-set verifiers { verifier: verifier } { authorized: false })
    (ok true)
  )
)

;; Close project
(define-public (close-project (project-id uint))
  (let ((proj (unwrap! (get-project project-id) ERR_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get owner proj)) ERR_UNAUTHORIZED)
    (map-set projects { project-id: project-id }
      (merge proj { is-active: false }))
    (ok true)
  )
)

;; title: progress-photo-verifier
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

