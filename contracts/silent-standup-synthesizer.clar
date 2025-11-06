;; title: silent-standup-synthesizer
;; version: 1.0.0
;; summary: Auto-posts updates generated from your git diff
;; description: Records code change summaries, generates automatic standup posts,
;;              tracks developer contributions, and maintains activity history
;;              providing transparency without meetings.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-update (err u202))
(define-constant err-already-posted (err u203))
(define-constant err-too-soon (err u204))
(define-constant err-unauthorized (err u205))
(define-constant err-summary-too-short (err u206))
(define-constant err-invalid-category (err u207))

(define-constant min-summary-length u10)
(define-constant min-time-between-updates u144) ;; ~24 hours in blocks
(define-constant max-updates-per-day u10)
(define-constant activity-score-multiplier u5)

;; Data Variables
(define-data-var update-counter uint u0)
(define-data-var total-developers uint u0)
(define-data-var contract-paused bool false)
(define-data-var current-day uint u0)

;; Data Maps
(define-map standup-updates
  { update-id: uint }
  {
    developer: principal,
    summary: (string-ascii 200),
    details: (string-ascii 500),
    category: (string-ascii 20),
    lines-changed: uint,
    files-modified: uint,
    timestamp: uint,
    visibility: (string-ascii 10),
    reactions: uint
  }
)

(define-map developer-updates
  { developer: principal, date: uint }
  { update-ids: (list 10 uint), count: uint }
)

(define-map developer-stats
  { developer: principal }
  {
    total-updates: uint,
    total-lines-changed: uint,
    total-files-modified: uint,
    last-update-time: uint,
    activity-score: uint,
    streak-days: uint
  }
)

(define-map developer-profile
  { developer: principal }
  {
    display-name: (string-ascii 50),
    team: (string-ascii 30),
    active: bool,
    joined-at: uint
  }
)

(define-map daily-summary
  { date: uint }
  {
    total-updates: uint,
    active-developers: uint,
    total-changes: uint
  }
)

(define-map update-reactions
  { update-id: uint, reactor: principal }
  { reaction-type: (string-ascii 10), timestamp: uint }
)

;; Private Functions

(define-private (is-valid-summary (summary (string-ascii 200)))
  (>= (len summary) min-summary-length)
)

(define-private (is-valid-category (category (string-ascii 20)))
  (or
    (is-eq category "feature")
    (is-eq category "bugfix")
    (is-eq category "refactor")
    (is-eq category "docs")
    (is-eq category "test")
    (is-eq category "chore")
  )
)

(define-private (increment-counter)
  (let ((current (var-get update-counter)))
    (var-set update-counter (+ current u1))
    current
  )
)

(define-private (calculate-activity-score (lines-changed uint) (files-modified uint))
  (+ (* lines-changed u1) (* files-modified activity-score-multiplier))
)

(define-private (get-current-day)
  (/ stacks-block-height u144) ;; Approximate day based on block height
)

(define-private (update-developer-stats (developer principal) (lines uint) (files uint))
  (let
    (
      (current-stats (default-to
        { total-updates: u0, total-lines-changed: u0, total-files-modified: u0, 
          last-update-time: u0, activity-score: u0, streak-days: u0 }
        (map-get? developer-stats { developer: developer })
      ))
      (today (get-current-day))
      (last-day (/ (get last-update-time current-stats) u144))
      (is-consecutive (is-eq (+ last-day u1) today))
      (new-streak (if is-consecutive (+ (get streak-days current-stats) u1) u1))
      (activity (calculate-activity-score lines files))
    )
    (map-set developer-stats
      { developer: developer }
      {
        total-updates: (+ (get total-updates current-stats) u1),
        total-lines-changed: (+ (get total-lines-changed current-stats) lines),
        total-files-modified: (+ (get total-files-modified current-stats) files),
        last-update-time: stacks-block-height,
        activity-score: (+ (get activity-score current-stats) activity),
        streak-days: new-streak
      }
    )
    true
  )
)

(define-private (can-post-update (developer principal))
  (let
    (
      (stats (map-get? developer-stats { developer: developer }))
    )
    (match stats
      current-stats
        (let
          (
            (last-update (get last-update-time current-stats))
            (time-diff (- stacks-block-height last-update))
          )
          (>= time-diff min-time-between-updates)
        )
      true
    )
  )
)

(define-private (update-daily-summary (date uint))
  (let
    (
      (current-summary (default-to
        { total-updates: u0, active-developers: u0, total-changes: u0 }
        (map-get? daily-summary { date: date })
      ))
    )
    (map-set daily-summary
      { date: date }
      {
        total-updates: (+ (get total-updates current-summary) u1),
        active-developers: (get active-developers current-summary),
        total-changes: (+ (get total-changes current-summary) u1)
      }
    )
    true
  )
)

;; Public Functions

(define-public (record-update 
    (summary (string-ascii 200)) 
    (details (string-ascii 500)) 
    (category (string-ascii 20))
    (lines-changed uint)
    (files-modified uint))
  (let
    (
      (update-id (increment-counter))
      (today (get-current-day))
    )
    (asserts! (not (var-get contract-paused)) err-owner-only)
    (asserts! (is-valid-summary summary) err-summary-too-short)
    (asserts! (is-valid-category category) err-invalid-category)
    (asserts! (can-post-update tx-sender) err-too-soon)
    
    (map-set standup-updates
      { update-id: update-id }
      {
        developer: tx-sender,
        summary: summary,
        details: details,
        category: category,
        lines-changed: lines-changed,
        files-modified: files-modified,
        timestamp: stacks-block-height,
        visibility: "public",
        reactions: u0
      }
    )
    
    (update-developer-stats tx-sender lines-changed files-modified)
    (update-daily-summary today)
    
    (ok update-id)
  )
)

(define-public (register-developer (display-name (string-ascii 50)) (team (string-ascii 30)))
  (let
    (
      (existing-profile (map-get? developer-profile { developer: tx-sender }))
    )
    (asserts! (is-none existing-profile) err-already-posted)
    
    (map-set developer-profile
      { developer: tx-sender }
      {
        display-name: display-name,
        team: team,
        active: true,
        joined-at: stacks-block-height
      }
    )
    
    (var-set total-developers (+ (var-get total-developers) u1))
    (ok true)
  )
)

(define-public (update-profile (display-name (string-ascii 50)) (team (string-ascii 30)))
  (let
    (
      (existing-profile (unwrap! (map-get? developer-profile { developer: tx-sender }) err-not-found))
    )
    (map-set developer-profile
      { developer: tx-sender }
      (merge existing-profile {
        display-name: display-name,
        team: team
      })
    )
    (ok true)
  )
)

(define-public (add-reaction (update-id uint) (reaction-type (string-ascii 10)))
  (let
    (
      (update (unwrap! (map-get? standup-updates { update-id: update-id }) err-not-found))
      (existing-reaction (map-get? update-reactions { update-id: update-id, reactor: tx-sender }))
    )
    (asserts! (is-none existing-reaction) err-already-posted)
    
    (map-set update-reactions
      { update-id: update-id, reactor: tx-sender }
      { reaction-type: reaction-type, timestamp: stacks-block-height }
    )
    
    (map-set standup-updates
      { update-id: update-id }
      (merge update { reactions: (+ (get reactions update) u1) })
    )
    
    (ok true)
  )
)

(define-public (toggle-active-status)
  (let
    (
      (profile (unwrap! (map-get? developer-profile { developer: tx-sender }) err-not-found))
    )
    (map-set developer-profile
      { developer: tx-sender }
      (merge profile { active: (not (get active profile)) })
    )
    (ok (not (get active profile)))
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

(define-read-only (get-update (update-id uint))
  (ok (map-get? standup-updates { update-id: update-id }))
)

(define-read-only (get-developer-stats (developer principal))
  (ok (map-get? developer-stats { developer: developer }))
)

(define-read-only (get-developer-profile (developer principal))
  (ok (map-get? developer-profile { developer: developer }))
)

(define-read-only (get-daily-summary (date uint))
  (ok (map-get? daily-summary { date: date }))
)

(define-read-only (get-total-updates)
  (ok (var-get update-counter))
)

(define-read-only (get-total-developers)
  (ok (var-get total-developers))
)

(define-read-only (get-reaction (update-id uint) (reactor principal))
  (ok (map-get? update-reactions { update-id: update-id, reactor: reactor }))
)

(define-read-only (is-paused)
  (ok (var-get contract-paused))
)

(define-read-only (can-developer-post (developer principal))
  (ok (can-post-update developer))
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

