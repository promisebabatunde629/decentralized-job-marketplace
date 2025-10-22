;; Freelance Escrow Contract
;; Peer-to-peer job marketplace with escrow and milestone payments

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-JOB-NOT-FOUND (err u101))
(define-constant ERR-INVALID-STATUS (err u102))
(define-constant ERR-INSUFFICIENT-FUNDS (err u103))
(define-constant ERR-ALREADY-ACCEPTED (err u104))
(define-constant ERR-MILESTONE-NOT-FOUND (err u105))
(define-constant ERR-INVALID-AMOUNT (err u106))
(define-constant ERR-DISPUTE-EXISTS (err u107))
(define-constant ERR-NOT-PARTICIPANT (err u108))
(define-constant ERR-ALREADY-RATED (err u109))

;; Job status constants
(define-constant STATUS-OPEN "open")
(define-constant STATUS-ASSIGNED "assigned")
(define-constant STATUS-IN-PROGRESS "in-progress")
(define-constant STATUS-SUBMITTED "submitted")
(define-constant STATUS-COMPLETED "completed")
(define-constant STATUS-DISPUTED "disputed")
(define-constant STATUS-CANCELLED "cancelled")

;; Data Variables
(define-data-var job-counter uint u0)
(define-data-var milestone-counter uint u0)
(define-data-var dispute-counter uint u0)

;; Data Maps

;; Job listings
(define-map jobs
  { job-id: uint }
  {
    client: principal,
    freelancer: (optional principal),
    title: (string-ascii 100),
    description: (string-ascii 500),
    total-amount: uint,
    escrow-amount: uint,
    status: (string-ascii 20),
    created-at: uint,
    deadline: uint,
    metadata-hash: (string-ascii 64)
  }
)

;; Milestones for jobs
(define-map milestones
  { milestone-id: uint }
  {
    job-id: uint,
    description: (string-ascii 200),
    amount: uint,
    completed: bool,
    approved: bool,
    submitted-at: uint,
    approved-at: uint
  }
)

;; Job to milestones mapping
(define-map job-milestones
  { job-id: uint, sequence: uint }
  { milestone-id: uint }
)

(define-map job-milestone-count
  { job-id: uint }
  { count: uint }
)

;; Escrow holdings
(define-map escrow
  { job-id: uint }
  {
    locked-amount: uint,
    released-amount: uint,
    refunded-amount: uint
  }
)

;; Disputes
(define-map disputes
  { dispute-id: uint }
  {
    job-id: uint,
    raised-by: principal,
    reason: (string-ascii 300),
    raised-at: uint,
    resolved: bool,
    resolution: (optional (string-ascii 200)),
    winner: (optional principal)
  }
)

;; Ratings
(define-map ratings
  { job-id: uint, rater: principal }
  {
    rating: uint,
    comment: (string-ascii 200),
    rated-at: uint
  }
)

;; User reputation
(define-map user-reputation
  { user: principal }
  {
    total-jobs: uint,
    completed-jobs: uint,
    total-rating: uint,
    rating-count: uint,
    total-earned: uint,
    total-spent: uint
  }
)

;; Applications
(define-map applications
  { job-id: uint, freelancer: principal }
  {
    proposal: (string-ascii 300),
    proposed-amount: uint,
    applied-at: uint,
    accepted: bool
  }
)

;; Private Functions

(define-private (is-job-client (job-id uint))
  (match (map-get? jobs { job-id: job-id })
    job (is-eq tx-sender (get client job))
    false
  )
)

(define-private (is-job-freelancer (job-id uint))
  (match (map-get? jobs { job-id: job-id })
    job (match (get freelancer job)
      freelancer (is-eq tx-sender freelancer)
      false
    )
    false
  )
)

(define-private (update-reputation (user principal) (is-freelancer bool) (job-amount uint) (is-completed bool))
  (let
    (
      (current-rep (default-to
        { total-jobs: u0, completed-jobs: u0, total-rating: u0, rating-count: u0, total-earned: u0, total-spent: u0 }
        (map-get? user-reputation { user: user })
      ))
    )
    (map-set user-reputation
      { user: user }
      (merge current-rep {
        total-jobs: (+ (get total-jobs current-rep) u1),
        completed-jobs: (if is-completed (+ (get completed-jobs current-rep) u1) (get completed-jobs current-rep)),
        total-earned: (if is-freelancer (+ (get total-earned current-rep) job-amount) (get total-earned current-rep)),
        total-spent: (if (not is-freelancer) (+ (get total-spent current-rep) job-amount) (get total-spent current-rep))
      })
    )
  )
)

;; Public Functions

;; Create a new job
(define-public (create-job
    (title (string-ascii 100))
    (description (string-ascii 500))
    (total-amount uint)
    (deadline uint)
    (metadata-hash (string-ascii 64))
  )
  (let
    (
      (new-job-id (+ (var-get job-counter) u1))
    )
    (asserts! (> total-amount u0) ERR-INVALID-AMOUNT)
    (var-set job-counter new-job-id)
    (map-set jobs
      { job-id: new-job-id }
      {
        client: tx-sender,
        freelancer: none,
        title: title,
        description: description,
        total-amount: total-amount,
        escrow-amount: u0,
        status: STATUS-OPEN,
        created-at: block-height,
        deadline: deadline,
        metadata-hash: metadata-hash
      }
    )
    (map-set escrow
      { job-id: new-job-id }
      { locked-amount: u0, released-amount: u0, refunded-amount: u0 }
    )
    (ok new-job-id)
  )
)

;; Apply for a job
(define-public (apply-for-job
    (job-id uint)
    (proposal (string-ascii 300))
    (proposed-amount uint)
  )
  (let
    (
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
    )
    (asserts! (is-eq (get status job) STATUS-OPEN) ERR-INVALID-STATUS)
    (asserts! (> proposed-amount u0) ERR-INVALID-AMOUNT)
    (map-set applications
      { job-id: job-id, freelancer: tx-sender }
      {
        proposal: proposal,
        proposed-amount: proposed-amount,
        applied-at: block-height,
        accepted: false
      }
    )
    (ok true)
  )
)

;; Accept freelancer for job
(define-public (accept-freelancer (job-id uint) (freelancer principal))
  (let
    (
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (application (unwrap! (map-get? applications { job-id: job-id, freelancer: freelancer }) ERR-NOT-AUTHORIZED))
    )
    (asserts! (is-job-client job-id) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status job) STATUS-OPEN) ERR-INVALID-STATUS)
    (map-set jobs
      { job-id: job-id }
      (merge job {
        freelancer: (some freelancer),
        status: STATUS-ASSIGNED,
        total-amount: (get proposed-amount application)
      })
    )
    (map-set applications
      { job-id: job-id, freelancer: freelancer }
      (merge application { accepted: true })
    )
    (ok true)
  )
)

;; Fund escrow
(define-public (fund-escrow (job-id uint) (amount uint))
  (let
    (
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (current-escrow (unwrap! (map-get? escrow { job-id: job-id }) ERR-JOB-NOT-FOUND))
    )
    (asserts! (is-job-client job-id) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    ;; In production: (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set escrow
      { job-id: job-id }
      (merge current-escrow {
        locked-amount: (+ (get locked-amount current-escrow) amount)
      })
    )
    (map-set jobs
      { job-id: job-id }
      (merge job {
        escrow-amount: (+ (get escrow-amount job) amount),
        status: STATUS-IN-PROGRESS
      })
    )
    (ok true)
  )
)

;; Add milestone
(define-public (add-milestone
    (job-id uint)
    (description (string-ascii 200))
    (amount uint)
  )
  (let
    (
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (new-milestone-id (+ (var-get milestone-counter) u1))
      (current-count (default-to u0 (get count (map-get? job-milestone-count { job-id: job-id }))))
      (next-sequence (+ current-count u1))
    )
    (asserts! (is-job-client job-id) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (var-set milestone-counter new-milestone-id)
    (map-set milestones
      { milestone-id: new-milestone-id }
      {
        job-id: job-id,
        description: description,
        amount: amount,
        completed: false,
        approved: false,
        submitted-at: u0,
        approved-at: u0
      }
    )
    (map-set job-milestones
      { job-id: job-id, sequence: next-sequence }
      { milestone-id: new-milestone-id }
    )
    (map-set job-milestone-count
      { job-id: job-id }
      { count: next-sequence }
    )
    (ok new-milestone-id)
  )
)

;; Submit milestone
(define-public (submit-milestone (milestone-id uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones { milestone-id: milestone-id }) ERR-MILESTONE-NOT-FOUND))
    )
    (asserts! (is-job-freelancer (get job-id milestone)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get completed milestone)) ERR-INVALID-STATUS)
    (map-set milestones
      { milestone-id: milestone-id }
      (merge milestone {
        completed: true,
        submitted-at: block-height
      })
    )
    (ok true)
  )
)

;; Approve milestone and release payment
(define-public (approve-milestone (milestone-id uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones { milestone-id: milestone-id }) ERR-MILESTONE-NOT-FOUND))
      (job-id (get job-id milestone))
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (current-escrow (unwrap! (map-get? escrow { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (freelancer (unwrap! (get freelancer job) ERR-NOT-AUTHORIZED))
      (payment-amount (get amount milestone))
    )
    (asserts! (is-job-client job-id) ERR-NOT-AUTHORIZED)
    (asserts! (get completed milestone) ERR-INVALID-STATUS)
    (asserts! (not (get approved milestone)) ERR-INVALID-STATUS)
    (asserts! (<= payment-amount (get locked-amount current-escrow)) ERR-INSUFFICIENT-FUNDS)
    ;; In production: (try! (as-contract (stx-transfer? payment-amount tx-sender freelancer)))
    (map-set milestones
      { milestone-id: milestone-id }
      (merge milestone {
        approved: true,
        approved-at: block-height
      })
    )
    (map-set escrow
      { job-id: job-id }
      (merge current-escrow {
        locked-amount: (- (get locked-amount current-escrow) payment-amount),
        released-amount: (+ (get released-amount current-escrow) payment-amount)
      })
    )
    (update-reputation freelancer true payment-amount true)
    (ok true)
  )
)

;; Complete job
(define-public (complete-job (job-id uint))
  (let
    (
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (freelancer (unwrap! (get freelancer job) ERR-NOT-AUTHORIZED))
    )
    (asserts! (is-job-client job-id) ERR-NOT-AUTHORIZED)
    (map-set jobs
      { job-id: job-id }
      (merge job { status: STATUS-COMPLETED })
    )
    (update-reputation tx-sender false (get total-amount job) true)
    (update-reputation freelancer true (get total-amount job) true)
    (ok true)
  )
)

;; Raise dispute
(define-public (raise-dispute (job-id uint) (reason (string-ascii 300)))
  (let
    (
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (new-dispute-id (+ (var-get dispute-counter) u1))
    )
    (asserts! (or (is-job-client job-id) (is-job-freelancer job-id)) ERR-NOT-PARTICIPANT)
    (asserts! (not (is-eq (get status job) STATUS-DISPUTED)) ERR-DISPUTE-EXISTS)
    (var-set dispute-counter new-dispute-id)
    (map-set disputes
      { dispute-id: new-dispute-id }
      {
        job-id: job-id,
        raised-by: tx-sender,
        reason: reason,
        raised-at: block-height,
        resolved: false,
        resolution: none,
        winner: none
      }
    )
    (map-set jobs
      { job-id: job-id }
      (merge job { status: STATUS-DISPUTED })
    )
    (ok new-dispute-id)
  )
)

;; Rate participant
(define-public (rate-participant (job-id uint) (rating uint) (comment (string-ascii 200)))
  (let
    (
      (job (unwrap! (map-get? jobs { job-id: job-id }) ERR-JOB-NOT-FOUND))
      (existing-rating (map-get? ratings { job-id: job-id, rater: tx-sender }))
      (target (if (is-job-client job-id)
        (unwrap! (get freelancer job) ERR-NOT-AUTHORIZED)
        (get client job)
      ))
      (target-rep (default-to
        { total-jobs: u0, completed-jobs: u0, total-rating: u0, rating-count: u0, total-earned: u0, total-spent: u0 }
        (map-get? user-reputation { user: target })
      ))
    )
    (asserts! (is-none existing-rating) ERR-ALREADY-RATED)
    (asserts! (or (is-job-client job-id) (is-job-freelancer job-id)) ERR-NOT-PARTICIPANT)
    (asserts! (is-eq (get status job) STATUS-COMPLETED) ERR-INVALID-STATUS)
    (asserts! (<= rating u5) ERR-INVALID-AMOUNT)
    (map-set ratings
      { job-id: job-id, rater: tx-sender }
      {
        rating: rating,
        comment: comment,
        rated-at: block-height
      }
    )
    (map-set user-reputation
      { user: target }
      (merge target-rep {
        total-rating: (+ (get total-rating target-rep) rating),
        rating-count: (+ (get rating-count target-rep) u1)
      })
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-job (job-id uint))
  (map-get? jobs { job-id: job-id })
)

(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id })
)

(define-read-only (get-escrow (job-id uint))
  (map-get? escrow { job-id: job-id })
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-rating (job-id uint) (rater principal))
  (map-get? ratings { job-id: job-id, rater: rater })
)

(define-read-only (get-reputation (user principal))
  (map-get? user-reputation { user: user })
)

(define-read-only (get-application (job-id uint) (freelancer principal))
  (map-get? applications { job-id: job-id, freelancer: freelancer })
)

(define-read-only (get-job-stats)
  (ok {
    total-jobs: (var-get job-counter),
    total-milestones: (var-get milestone-counter),
    total-disputes: (var-get dispute-counter)
  })
)


;; title: freelance-escrow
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

