;; Central Line Infection Coordinator
;; Smart contract for managing central venous catheter insertions, monitoring dwell times,
;; tracking infection rates, coordinating removal, and preventing CLABSIs

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_CATHETER_NOT_FOUND (err u101))
(define-constant ERR_CATHETER_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_PARAMETERS (err u103))
(define-constant ERR_CATHETER_ALREADY_REMOVED (err u104))
(define-constant ERR_INVALID_COMPLIANCE_SCORE (err u105))
(define-constant ERR_ASSESSMENT_NOT_FOUND (err u106))

;; Maximum dwell time in days (recommended threshold)
(define-constant MAX_RECOMMENDED_DWELL_TIME u14)

;; Data Variables
(define-data-var catheter-id-nonce uint u0)
(define-data-var infection-id-nonce uint u0)
(define-data-var total-catheters uint u0)
(define-data-var total-infections uint u0)
(define-data-var total-catheter-days uint u0)

;; Data Maps

;; Catheter records
(define-map catheters
  { catheter-id: uint }
  {
    patient-id: (string-ascii 64),
    insertion-date: uint,
    insertion-provider: principal,
    catheter-type: (string-ascii 50),
    insertion-site: (string-ascii 50),
    bundle-compliance-score: uint,
    is-active: bool,
    removal-date: (optional uint),
    removal-reason: (optional (string-ascii 100))
  }
)

;; Daily assessments for catheters
(define-map daily-assessments
  { catheter-id: uint, assessment-date: uint }
  {
    assessed-by: principal,
    medical-necessity: bool,
    planned-removal-date: (optional uint),
    notes: (string-ascii 200)
  }
)

;; Infection events
(define-map infections
  { infection-id: uint }
  {
    catheter-id: uint,
    detection-date: uint,
    organism: (string-ascii 100),
    reported-by: principal,
    confirmed: bool,
    outcome: (optional (string-ascii 100))
  }
)

;; Provider authorization
(define-map authorized-providers
  { provider: principal }
  { authorized: bool, role: (string-ascii 50) }
)

;; Catheter index by patient
(define-map patient-catheters
  { patient-id: (string-ascii 64) }
  { catheter-ids: (list 50 uint) }
)

;; Private Functions

;; Check if provider is authorized
(define-private (is-authorized (provider principal))
  (default-to false
    (get authorized (map-get? authorized-providers { provider: provider }))
  )
)

;; Calculate dwell time in days
(define-private (calculate-days (start-date uint) (end-date uint))
  (/ (- end-date start-date) u86400)
)

;; Check if compliance score is valid (0-100)
(define-private (is-valid-compliance-score (score uint))
  (and (>= score u0) (<= score u100))
)

;; Public Functions

;; Initialize contract owner as authorized provider
(define-public (initialize)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (ok (map-set authorized-providers
      { provider: CONTRACT_OWNER }
      { authorized: true, role: "administrator" }
    ))
  )
)

;; Authorize a provider
(define-public (authorize-provider (provider principal) (role (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (ok (map-set authorized-providers
      { provider: provider }
      { authorized: true, role: role }
    ))
  )
)

;; Register a new catheter insertion
(define-public (register-catheter
    (patient-id (string-ascii 64))
    (catheter-type (string-ascii 50))
    (insertion-site (string-ascii 50))
    (bundle-compliance-score uint)
  )
  (let
    (
      (new-catheter-id (+ (var-get catheter-id-nonce) u1))
      (current-time block-height)
    )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-valid-compliance-score bundle-compliance-score) ERR_INVALID_COMPLIANCE_SCORE)
    (asserts! (> (len patient-id) u0) ERR_INVALID_PARAMETERS)
    
    (map-set catheters
      { catheter-id: new-catheter-id }
      {
        patient-id: patient-id,
        insertion-date: current-time,
        insertion-provider: tx-sender,
        catheter-type: catheter-type,
        insertion-site: insertion-site,
        bundle-compliance-score: bundle-compliance-score,
        is-active: true,
        removal-date: none,
        removal-reason: none
      }
    )
    
    (var-set catheter-id-nonce new-catheter-id)
    (var-set total-catheters (+ (var-get total-catheters) u1))
    
    (ok new-catheter-id)
  )
)

;; Record daily assessment
(define-public (record-daily-assessment
    (catheter-id uint)
    (medical-necessity bool)
    (planned-removal-date (optional uint))
    (notes (string-ascii 200))
  )
  (let
    (
      (catheter (unwrap! (map-get? catheters { catheter-id: catheter-id }) ERR_CATHETER_NOT_FOUND))
      (current-time block-height)
    )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (get is-active catheter) ERR_CATHETER_ALREADY_REMOVED)
    
    (map-set daily-assessments
      { catheter-id: catheter-id, assessment-date: current-time }
      {
        assessed-by: tx-sender,
        medical-necessity: medical-necessity,
        planned-removal-date: planned-removal-date,
        notes: notes
      }
    )
    
    (ok true)
  )
)

;; Report an infection
(define-public (report-infection
    (catheter-id uint)
    (organism (string-ascii 100))
    (confirmed bool)
  )
  (let
    (
      (catheter (unwrap! (map-get? catheters { catheter-id: catheter-id }) ERR_CATHETER_NOT_FOUND))
      (new-infection-id (+ (var-get infection-id-nonce) u1))
      (current-time block-height)
    )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    
    (map-set infections
      { infection-id: new-infection-id }
      {
        catheter-id: catheter-id,
        detection-date: current-time,
        organism: organism,
        reported-by: tx-sender,
        confirmed: confirmed,
        outcome: none
      }
    )
    
    (var-set infection-id-nonce new-infection-id)
    (var-set total-infections (+ (var-get total-infections) u1))
    
    (ok new-infection-id)
  )
)

;; Remove catheter
(define-public (remove-catheter
    (catheter-id uint)
    (removal-reason (string-ascii 100))
  )
  (let
    (
      (catheter (unwrap! (map-get? catheters { catheter-id: catheter-id }) ERR_CATHETER_NOT_FOUND))
      (current-time block-height)
      (dwell-days (calculate-days (get insertion-date catheter) current-time))
    )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (get is-active catheter) ERR_CATHETER_ALREADY_REMOVED)
    
    (map-set catheters
      { catheter-id: catheter-id }
      (merge catheter {
        is-active: false,
        removal-date: (some current-time),
        removal-reason: (some removal-reason)
      })
    )
    
    (var-set total-catheter-days (+ (var-get total-catheter-days) dwell-days))
    
    (ok true)
  )
)

;; Update bundle compliance score
(define-public (update-bundle-compliance
    (catheter-id uint)
    (new-score uint)
  )
  (let
    (
      (catheter (unwrap! (map-get? catheters { catheter-id: catheter-id }) ERR_CATHETER_NOT_FOUND))
    )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-valid-compliance-score new-score) ERR_INVALID_COMPLIANCE_SCORE)
    
    (map-set catheters
      { catheter-id: catheter-id }
      (merge catheter { bundle-compliance-score: new-score })
    )
    
    (ok true)
  )
)

;; Update infection outcome
(define-public (update-infection-outcome
    (infection-id uint)
    (outcome (string-ascii 100))
  )
  (let
    (
      (infection (unwrap! (map-get? infections { infection-id: infection-id }) ERR_CATHETER_NOT_FOUND))
    )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    
    (map-set infections
      { infection-id: infection-id }
      (merge infection { outcome: (some outcome) })
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get catheter details
(define-read-only (get-catheter-details (catheter-id uint))
  (map-get? catheters { catheter-id: catheter-id })
)

;; Get daily assessment
(define-read-only (get-daily-assessment (catheter-id uint) (assessment-date uint))
  (map-get? daily-assessments { catheter-id: catheter-id, assessment-date: assessment-date })
)

;; Get infection details
(define-read-only (get-infection-details (infection-id uint))
  (map-get? infections { infection-id: infection-id })
)

;; Calculate current dwell time
(define-read-only (calculate-dwell-time (catheter-id uint))
  (match (map-get? catheters { catheter-id: catheter-id })
    catheter
      (if (get is-active catheter)
        (ok (calculate-days (get insertion-date catheter) block-height))
        (match (get removal-date catheter)
          removal-date (ok (calculate-days (get insertion-date catheter) removal-date))
          (ok u0)
        )
      )
    ERR_CATHETER_NOT_FOUND
  )
)

;; Check if dwell time exceeds recommendation
(define-read-only (is-dwell-time-exceeded (catheter-id uint))
  (match (calculate-dwell-time catheter-id)
    dwell-days (ok (> dwell-days MAX_RECOMMENDED_DWELL_TIME))
    error (err error)
  )
)

;; Get total infection count
(define-read-only (get-infection-count)
  (ok (var-get total-infections))
)

;; Get total catheter count
(define-read-only (get-total-catheters)
  (ok (var-get total-catheters))
)

;; Get total catheter days
(define-read-only (get-total-catheter-days)
  (ok (var-get total-catheter-days))
)

;; Calculate CLABSI rate per 1000 catheter days
(define-read-only (calculate-clabsi-rate)
  (let
    (
      (infection-count (var-get total-infections))
      (catheter-days (var-get total-catheter-days))
    )
    (if (> catheter-days u0)
      (ok (/ (* infection-count u1000) catheter-days))
      (ok u0)
    )
  )
)

;; Check if provider is authorized (read-only)
(define-read-only (check-provider-authorization (provider principal))
  (ok (is-authorized provider))
)

;; Get provider details
(define-read-only (get-provider-details (provider principal))
  (map-get? authorized-providers { provider: provider })
)

