;; future-regret-linter
;; Flags phrasing likely to backfire under hindsight

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-score (err u201))
(define-constant err-phrase-not-found (err u202))
(define-constant err-pattern-exists (err u203))
(define-constant err-invalid-severity (err u204))
(define-constant err-analysis-failed (err u205))

;; Severity levels
(define-constant severity-low u1)
(define-constant severity-medium u2)
(define-constant severity-high u3)
(define-constant severity-critical u4)

;; Score thresholds (0-100)
(define-constant safe-threshold u75)
(define-constant warning-threshold u50)
(define-constant dangerous-threshold u25)

;; Data Variables
(define-data-var pattern-counter uint u0)
(define-data-var analysis-counter uint u0)
(define-data-var total-flagged uint u0)
(define-data-var default-risk-weight uint u50)

;; Data Maps

;; Store problematic patterns
(define-map regret-patterns
  { pattern-id: uint }
  {
    pattern-hash: (buff 32),
    description: (string-ascii 200),
    severity: uint,
    historical-regret-rate: uint,
    category: (string-ascii 50),
    added-by: principal,
    timestamp: uint,
    flagged-count: uint
  }
)

;; Analysis results
(define-map phrase-analysis
  { analysis-id: uint }
  {
    phrase-hash: (buff 32),
    submitter: principal,
    viability-score: uint,
    risk-flags: uint,
    matched-patterns: (list 10 uint),
    timestamp: uint,
    reviewed: bool
  }
)

;; Historical tracking
(define-map regret-history
  { phrase-hash: (buff 32) }
  {
    times-flagged: uint,
    times-verified-problematic: uint,
    average-severity: uint,
    last-flagged: uint
  }
)

;; Pattern categories for organization
(define-map category-stats
  { category: (string-ascii 50) }
  {
    total-patterns: uint,
    total-flags: uint,
    average-severity: uint
  }
)

;; User contribution tracking
(define-map contributor-stats
  { contributor: principal }
  {
    patterns-added: uint,
    analyses-submitted: uint,
    accurate-predictions: uint,
    contribution-score: uint
  }
)

;; Private Functions

(define-private (calculate-viability-score (risk-flags uint) (severity-sum uint))
  (let
    (
      (risk-penalty (* risk-flags u10))
      (severity-penalty (* severity-sum u5))
      (total-penalty (+ risk-penalty severity-penalty))
      (base-score u100)
    )
    (if (> total-penalty base-score)
      u0
      (- base-score total-penalty)
    )
  )
)

(define-private (calculate-severity-average (severity-sum uint) (count uint))
  (if (> count u0)
    (/ severity-sum count)
    u0
  )
)

(define-private (update-contributor-stats-internal (contributor principal) (is-accurate bool))
  (let
    (
      (current-stats (default-to
        { patterns-added: u0, analyses-submitted: u0, accurate-predictions: u0, contribution-score: u50 }
        (map-get? contributor-stats { contributor: contributor })
      ))
      (new-analyses (+ (get analyses-submitted current-stats) u1))
      (new-accurate (if is-accurate (+ (get accurate-predictions current-stats) u1) (get accurate-predictions current-stats)))
      (accuracy-rate (if (> new-analyses u0) (/ (* new-accurate u100) new-analyses) u50))
    )
    (map-set contributor-stats
      { contributor: contributor }
      (merge current-stats
        {
          analyses-submitted: new-analyses,
          accurate-predictions: new-accurate,
          contribution-score: accuracy-rate
        }
      )
    )
  )
)

(define-private (update-pattern-flagged-count (pattern-id uint))
  (let
    (
      (pattern (unwrap-panic (map-get? regret-patterns { pattern-id: pattern-id })))
    )
    (map-set regret-patterns
      { pattern-id: pattern-id }
      (merge pattern { flagged-count: (+ (get flagged-count pattern) u1) })
    )
  )
)

(define-private (update-category-stats-internal (category (string-ascii 50)) (severity uint))
  (let
    (
      (current-stats (default-to
        { total-patterns: u0, total-flags: u0, average-severity: u0 }
        (map-get? category-stats { category: category })
      ))
      (new-flags (+ (get total-flags current-stats) u1))
      (new-avg-severity (/ (+ (* (get average-severity current-stats) (get total-flags current-stats)) severity) new-flags))
    )
    (map-set category-stats
      { category: category }
      {
        total-patterns: (get total-patterns current-stats),
        total-flags: new-flags,
        average-severity: new-avg-severity
      }
    )
  )
)

;; Public Functions

(define-public (add-regret-pattern 
  (pattern-hash (buff 32)) 
  (description (string-ascii 200)) 
  (severity uint) 
  (historical-regret-rate uint)
  (category (string-ascii 50)))
  (let
    (
      (pattern-id (+ (var-get pattern-counter) u1))
    )
    (asserts! (and (>= severity severity-low) (<= severity severity-critical)) err-invalid-severity)
    (asserts! (<= historical-regret-rate u100) err-invalid-score)
    
    (map-set regret-patterns
      { pattern-id: pattern-id }
      {
        pattern-hash: pattern-hash,
        description: description,
        severity: severity,
        historical-regret-rate: historical-regret-rate,
        category: category,
        added-by: tx-sender,
        timestamp: stacks-block-height,
        flagged-count: u0
      }
    )
    
    ;; Update category stats
    (let
      (
        (current-category (default-to
          { total-patterns: u0, total-flags: u0, average-severity: u0 }
          (map-get? category-stats { category: category })
        ))
      )
      (map-set category-stats
        { category: category }
        (merge current-category { total-patterns: (+ (get total-patterns current-category) u1) })
      )
    )
    
    ;; Update contributor stats
    (let
      (
        (current-contributor (default-to
          { patterns-added: u0, analyses-submitted: u0, accurate-predictions: u0, contribution-score: u50 }
          (map-get? contributor-stats { contributor: tx-sender })
        ))
      )
      (map-set contributor-stats
        { contributor: tx-sender }
        (merge current-contributor { patterns-added: (+ (get patterns-added current-contributor) u1) })
      )
    )
    
    (var-set pattern-counter pattern-id)
    (ok pattern-id)
  )
)

(define-public (analyze-phrase (phrase-hash (buff 32)) (matched-pattern-ids (list 10 uint)))
  (let
    (
      (analysis-id (+ (var-get analysis-counter) u1))
      (risk-flag-count (len matched-pattern-ids))
      (severity-sum (fold + (map get-pattern-severity matched-pattern-ids) u0))
      (viability (calculate-viability-score risk-flag-count severity-sum))
    )
    (map-set phrase-analysis
      { analysis-id: analysis-id }
      {
        phrase-hash: phrase-hash,
        submitter: tx-sender,
        viability-score: viability,
        risk-flags: risk-flag-count,
        matched-patterns: matched-pattern-ids,
        timestamp: stacks-block-height,
        reviewed: false
      }
    )
    
    ;; Update regret history
    (let
      (
        (current-history (default-to
          { times-flagged: u0, times-verified-problematic: u0, average-severity: u0, last-flagged: u0 }
          (map-get? regret-history { phrase-hash: phrase-hash })
        ))
        (new-times-flagged (+ (get times-flagged current-history) u1))
        (new-avg-severity (calculate-severity-average severity-sum risk-flag-count))
      )
      (map-set regret-history
        { phrase-hash: phrase-hash }
        {
          times-flagged: new-times-flagged,
          times-verified-problematic: (get times-verified-problematic current-history),
          average-severity: new-avg-severity,
          last-flagged: stacks-block-height
        }
      )
    )
    
    (var-set analysis-counter analysis-id)
    (var-set total-flagged (+ (var-get total-flagged) risk-flag-count))
    (update-contributor-stats-internal tx-sender true)
    (ok { analysis-id: analysis-id, viability-score: viability, risk-flags: risk-flag-count })
  )
)

(define-public (verify-regret (phrase-hash (buff 32)) (was-problematic bool))
  (let
    (
      (history (unwrap! (map-get? regret-history { phrase-hash: phrase-hash }) err-phrase-not-found))
    )
    (if was-problematic
      (map-set regret-history
        { phrase-hash: phrase-hash }
        (merge history { times-verified-problematic: (+ (get times-verified-problematic history) u1) })
      )
      true
    )
    (ok was-problematic)
  )
)

(define-public (update-pattern-severity (pattern-id uint) (new-severity uint))
  (let
    (
      (pattern (unwrap! (map-get? regret-patterns { pattern-id: pattern-id }) err-pattern-exists))
    )
    (asserts! (is-eq tx-sender (get added-by pattern)) err-owner-only)
    (asserts! (and (>= new-severity severity-low) (<= new-severity severity-critical)) err-invalid-severity)
    
    (map-set regret-patterns
      { pattern-id: pattern-id }
      (merge pattern { severity: new-severity })
    )
    (ok true)
  )
)

(define-public (mark-analysis-reviewed (analysis-id uint))
  (let
    (
      (analysis (unwrap! (map-get? phrase-analysis { analysis-id: analysis-id }) err-phrase-not-found))
    )
    (map-set phrase-analysis
      { analysis-id: analysis-id }
      (merge analysis { reviewed: true })
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-pattern (pattern-id uint))
  (map-get? regret-patterns { pattern-id: pattern-id })
)

(define-read-only (get-analysis (analysis-id uint))
  (map-get? phrase-analysis { analysis-id: analysis-id })
)

(define-read-only (get-regret-history (phrase-hash (buff 32)))
  (map-get? regret-history { phrase-hash: phrase-hash })
)

(define-read-only (get-category-stats (category (string-ascii 50)))
  (map-get? category-stats { category: category })
)

(define-read-only (get-contributor-stats (contributor principal))
  (map-get? contributor-stats { contributor: contributor })
)

(define-read-only (get-pattern-count)
  (var-get pattern-counter)
)

(define-read-only (get-analysis-count)
  (var-get analysis-counter)
)

(define-read-only (get-total-flagged)
  (var-get total-flagged)
)

(define-read-only (is-phrase-safe (viability-score uint))
  (>= viability-score safe-threshold)
)

(define-read-only (get-risk-level (viability-score uint))
  (if (>= viability-score safe-threshold)
    (ok "safe")
    (if (>= viability-score warning-threshold)
      (ok "warning")
      (if (>= viability-score dangerous-threshold)
        (ok "dangerous")
        (ok "critical")
      )
    )
  )
)

;; Helper function for map
(define-private (get-pattern-severity (pattern-id uint))
  (match (map-get? regret-patterns { pattern-id: pattern-id })
    pattern (get severity pattern)
    u0
  )
)

;; title: future-regret-linter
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

