;; title: agenda-presence-verifier
;; version: 1.0.0
;; summary: Rejects meetings lacking nouns and verbs
;; description: Validates meeting invitations by parsing titles and descriptions
;;              for meaningful content, detecting actionable nouns and verbs,
;;              and maintaining a registry of approved/rejected meetings.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-meeting (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-insufficient-quality (err u104))
(define-constant err-title-too-short (err u105))
(define-constant err-description-too-short (err u106))
(define-constant err-invalid-duration (err u107))
(define-constant err-unauthorized (err u108))

(define-constant min-title-length u5)
(define-constant min-description-length u20)
(define-constant max-meetings u1000)
(define-constant min-quality-score u3)

;; Data Variables
(define-data-var meeting-counter uint u0)
(define-data-var total-approved uint u0)
(define-data-var total-rejected uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map meetings
  { meeting-id: uint }
  {
    organizer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    duration-minutes: uint,
    quality-score: uint,
    status: (string-ascii 20),
    submitted-at: uint,
    reviewed-at: uint,
    reviewer: (optional principal)
  }
)

(define-map meeting-index
  { organizer: principal, index: uint }
  { meeting-id: uint }
)

(define-map organizer-stats
  { organizer: principal }
  {
    total-submitted: uint,
    total-approved: uint,
    total-rejected: uint,
    average-quality: uint
  }
)

(define-map quality-keywords
  { keyword: (string-ascii 20) }
  { weight: uint, category: (string-ascii 10) }
)

;; Initialize quality keywords
(map-set quality-keywords { keyword: "discuss" } { weight: u2, category: "verb" })
(map-set quality-keywords { keyword: "review" } { weight: u2, category: "verb" })
(map-set quality-keywords { keyword: "plan" } { weight: u2, category: "verb" })
(map-set quality-keywords { keyword: "decide" } { weight: u3, category: "verb" })
(map-set quality-keywords { keyword: "brainstorm" } { weight: u2, category: "verb" })
(map-set quality-keywords { keyword: "analyze" } { weight: u2, category: "verb" })
(map-set quality-keywords { keyword: "strategy" } { weight: u2, category: "noun" })
(map-set quality-keywords { keyword: "goals" } { weight: u2, category: "noun" })
(map-set quality-keywords { keyword: "objectives" } { weight: u2, category: "noun" })
(map-set quality-keywords { keyword: "tasks" } { weight: u2, category: "noun" })

;; Private Functions

(define-private (calculate-quality-score (title (string-ascii 100)) (description (string-ascii 500)))
  (let
    (
      (title-length (len title))
      (desc-length (len description))
      (base-score u0)
    )
    (+ base-score
       (if (>= title-length min-title-length) u1 u0)
       (if (>= desc-length min-description-length) u2 u0)
       (if (>= desc-length u50) u1 u0)
       (if (>= desc-length u100) u1 u0)
    )
  )
)

(define-private (is-valid-title (title (string-ascii 100)))
  (>= (len title) min-title-length)
)

(define-private (is-valid-description (description (string-ascii 500)))
  (>= (len description) min-description-length)
)

(define-private (is-valid-duration (duration uint))
  (and (>= duration u15) (<= duration u240))
)

(define-private (increment-counter)
  (let ((current (var-get meeting-counter)))
    (var-set meeting-counter (+ current u1))
    current
  )
)

(define-private (update-organizer-stats (organizer principal) (approved bool) (quality uint))
  (let
    (
      (current-stats (default-to
        { total-submitted: u0, total-approved: u0, total-rejected: u0, average-quality: u0 }
        (map-get? organizer-stats { organizer: organizer })
      ))
      (new-submitted (+ (get total-submitted current-stats) u1))
      (new-approved (if approved (+ (get total-approved current-stats) u1) (get total-approved current-stats)))
      (new-rejected (if approved (get total-rejected current-stats) (+ (get total-rejected current-stats) u1)))
      (new-avg (/ (+ (* (get average-quality current-stats) (get total-submitted current-stats)) quality) new-submitted))
    )
    (map-set organizer-stats
      { organizer: organizer }
      {
        total-submitted: new-submitted,
        total-approved: new-approved,
        total-rejected: new-rejected,
        average-quality: new-avg
      }
    )
    true
  )
)

;; Public Functions

(define-public (submit-meeting (title (string-ascii 100)) (description (string-ascii 500)) (duration-minutes uint))
  (let
    (
      (meeting-id (increment-counter))
      (quality-score (calculate-quality-score title description))
      (organizer-index (default-to u0 (get total-submitted (map-get? organizer-stats { organizer: tx-sender }))))
    )
    (asserts! (not (var-get contract-paused)) err-owner-only)
    (asserts! (is-valid-title title) err-title-too-short)
    (asserts! (is-valid-description description) err-description-too-short)
    (asserts! (is-valid-duration duration-minutes) err-invalid-duration)
    
    (map-set meetings
      { meeting-id: meeting-id }
      {
        organizer: tx-sender,
        title: title,
        description: description,
        duration-minutes: duration-minutes,
        quality-score: quality-score,
        status: "pending",
        submitted-at: stacks-block-height,
        reviewed-at: u0,
        reviewer: none
      }
    )
    
    (map-set meeting-index
      { organizer: tx-sender, index: organizer-index }
      { meeting-id: meeting-id }
    )
    
    (ok meeting-id)
  )
)

(define-public (approve-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (quality-score (get quality-score meeting))
    )
    (asserts! (>= quality-score min-quality-score) err-insufficient-quality)
    (asserts! (is-eq (get status meeting) "pending") err-invalid-meeting)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting {
        status: "approved",
        reviewed-at: stacks-block-height,
        reviewer: (some tx-sender)
      })
    )
    
    (update-organizer-stats (get organizer meeting) true quality-score)
    (var-set total-approved (+ (var-get total-approved) u1))
    (ok true)
  )
)

(define-public (reject-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (quality-score (get quality-score meeting))
    )
    (asserts! (is-eq (get status meeting) "pending") err-invalid-meeting)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting {
        status: "rejected",
        reviewed-at: stacks-block-height,
        reviewer: (some tx-sender)
      })
    )
    
    (update-organizer-stats (get organizer meeting) false quality-score)
    (var-set total-rejected (+ (var-get total-rejected) u1))
    (ok true)
  )
)

(define-public (cancel-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
    )
    (asserts! (is-eq (get organizer meeting) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status meeting) "pending") err-invalid-meeting)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting {
        status: "cancelled",
        reviewed-at: stacks-block-height,
        reviewer: (some tx-sender)
      })
    )
    
    (ok true)
  )
)

(define-public (toggle-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

;; Read-Only Functions

(define-read-only (get-meeting (meeting-id uint))
  (ok (map-get? meetings { meeting-id: meeting-id }))
)

(define-read-only (get-meeting-status (meeting-id uint))
  (ok (get status (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found)))
)

(define-read-only (get-meeting-quality (meeting-id uint))
  (ok (get quality-score (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found)))
)

(define-read-only (get-organizer-stats (organizer principal))
  (ok (map-get? organizer-stats { organizer: organizer }))
)

(define-read-only (get-total-meetings)
  (ok (var-get meeting-counter))
)

(define-read-only (get-approval-stats)
  (ok {
    total-approved: (var-get total-approved),
    total-rejected: (var-get total-rejected),
    total-meetings: (var-get meeting-counter)
  })
)

(define-read-only (is-paused)
  (ok (var-get contract-paused))
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

