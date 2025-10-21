;; Incident Reporter Smart Contract
;; A comprehensive system for reporting and tracking neighborhood safety incidents
;; with privacy-preserving features and community verification capabilities

;; =================================
;; CONSTANTS AND ERROR CODES
;; =================================

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_INCIDENT_NOT_FOUND (err u101))
(define-constant ERR_INVALID_INCIDENT_TYPE (err u102))
(define-constant ERR_ALREADY_VOTED (err u103))
(define-constant ERR_INCIDENT_RESOLVED (err u104))
(define-constant ERR_INVALID_PRIORITY (err u105))
(define-constant ERR_INVALID_STATUS (err u106))
(define-constant ERR_SELF_VERIFICATION_NOT_ALLOWED (err u107))
(define-constant ERR_INSUFFICIENT_VERIFICATION (err u108))

;; Status constants
(define-constant STATUS_REPORTED u0)
(define-constant STATUS_INVESTIGATING u1)
(define-constant STATUS_RESOLVED u2)
(define-constant STATUS_DISMISSED u3)

;; Priority constants
(define-constant PRIORITY_LOW u0)
(define-constant PRIORITY_MEDIUM u1)
(define-constant PRIORITY_HIGH u2)
(define-constant PRIORITY_EMERGENCY u3)

;; Verification thresholds
(define-constant VERIFICATION_THRESHOLD u3)

;; =================================
;; DATA STRUCTURES
;; =================================

;; Main incident record structure
(define-map incidents
  { incident-id: uint }
  {
    reporter: principal,
    incident-type: (string-ascii 50),
    description: (string-utf8 500),
    location-id: uint,
    timestamp: uint,
    priority: uint,
    status: uint,
    verification-count: uint,
    investigation-notes: (optional (string-utf8 1000)),
    resolution-notes: (optional (string-utf8 1000))
  }
)

;; Verification tracking - who verified what incident
(define-map incident-verifications
  { incident-id: uint, verifier: principal }
  { verified: bool, timestamp: uint }
)

;; User statistics and reputation
(define-map user-stats
  { user: principal }
  {
    incidents-reported: uint,
    incidents-verified: uint,
    reputation-score: uint,
    join-date: uint
  }
)

;; Location tracking for incident clustering
(define-map location-incidents
  { location-id: uint }
  { incident-count: uint, last-incident: uint }
)

;; Incident type categorization
(define-map incident-types
  { type-name: (string-ascii 50) }
  { is-active: bool, incident-count: uint }
)

;; =================================
;; DATA VARIABLES
;; =================================

;; Counters and state
(define-data-var next-incident-id uint u1)
(define-data-var contract-owner principal tx-sender)
(define-data-var total-incidents uint u0)
(define-data-var emergency-contact principal tx-sender)

;; =================================
;; PRIVATE HELPER FUNCTIONS
;; =================================

;; Validate incident type
(define-private (is-valid-incident-type (incident-type (string-ascii 50)))
  (or 
    (is-eq incident-type "theft")
    (is-eq incident-type "vandalism")
    (is-eq incident-type "suspicious-activity")
    (is-eq incident-type "noise-complaint")
    (is-eq incident-type "public-safety")
    (is-eq incident-type "traffic-violation")
    (is-eq incident-type "drug-activity")
    (is-eq incident-type "domestic-disturbance")
    (is-eq incident-type "emergency")
    (is-eq incident-type "other")
  )
)

;; Validate priority level
(define-private (is-valid-priority (priority uint))
  (<= priority PRIORITY_EMERGENCY)
)

;; Validate status
(define-private (is-valid-status (status uint))
  (<= status STATUS_DISMISSED)
)

;; Calculate reputation score based on activity
(define-private (calculate-reputation (reports uint) (verifications uint))
  (+ (* reports u10) (* verifications u5))
)

;; Update user statistics
(define-private (update-user-stats (user principal) (reports-increment uint) (verifications-increment uint))
  (let (
    (current-stats (default-to 
      { incidents-reported: u0, incidents-verified: u0, reputation-score: u0, join-date: stacks-block-height }
      (map-get? user-stats { user: user })
    ))
    (new-reports (+ (get incidents-reported current-stats) reports-increment))
    (new-verifications (+ (get incidents-verified current-stats) verifications-increment))
  )
    (map-set user-stats { user: user } 
      (merge current-stats {
        incidents-reported: new-reports,
        incidents-verified: new-verifications,
        reputation-score: (calculate-reputation new-reports new-verifications)
      })
    )
  )
)

;; =================================
;; PUBLIC FUNCTIONS - INCIDENT MANAGEMENT
;; =================================

;; Report a new incident
(define-public (report-incident 
  (incident-type (string-ascii 50))
  (description (string-utf8 500))
  (location-id uint)
  (priority uint)
)
  (let (
    (incident-id (var-get next-incident-id))
    (current-location-data (default-to { incident-count: u0, last-incident: u0 } 
                           (map-get? location-incidents { location-id: location-id })))
  )
    (asserts! (is-valid-incident-type incident-type) ERR_INVALID_INCIDENT_TYPE)
    (asserts! (is-valid-priority priority) ERR_INVALID_PRIORITY)
    
    ;; Store incident record
    (map-set incidents { incident-id: incident-id } {
      reporter: tx-sender,
      incident-type: incident-type,
      description: description,
      location-id: location-id,
      timestamp: stacks-block-height,
      priority: priority,
      status: STATUS_REPORTED,
      verification-count: u0,
      investigation-notes: none,
      resolution-notes: none
    })
    
    ;; Update counters and statistics
    (var-set next-incident-id (+ incident-id u1))
    (var-set total-incidents (+ (var-get total-incidents) u1))
    
    ;; Update location tracking
    (map-set location-incidents { location-id: location-id } {
      incident-count: (+ (get incident-count current-location-data) u1),
      last-incident: stacks-block-height
    })
    
    ;; Update incident type tracking
    (let (
      (type-data (default-to { is-active: true, incident-count: u0 }
                             (map-get? incident-types { type-name: incident-type })))
    )
      (map-set incident-types { type-name: incident-type } {
        is-active: true,
        incident-count: (+ (get incident-count type-data) u1)
      })
    )
    
    ;; Update user statistics
    (update-user-stats tx-sender u1 u0)
    
    (ok incident-id)
  )
)

;; Verify an incident (community verification)
(define-public (verify-incident (incident-id uint))
  (let (
    (incident-data (unwrap! (map-get? incidents { incident-id: incident-id }) ERR_INCIDENT_NOT_FOUND))
    (verification-key { incident-id: incident-id, verifier: tx-sender })
  )
    ;; Check that incident exists and is not resolved
    (asserts! (not (is-eq (get status incident-data) STATUS_RESOLVED)) ERR_INCIDENT_RESOLVED)
    
    ;; Prevent self-verification
    (asserts! (not (is-eq tx-sender (get reporter incident-data))) ERR_SELF_VERIFICATION_NOT_ALLOWED)
    
    ;; Check if already verified by this user
    (asserts! (is-none (map-get? incident-verifications verification-key)) ERR_ALREADY_VOTED)
    
    ;; Record verification
    (map-set incident-verifications verification-key {
      verified: true,
      timestamp: stacks-block-height
    })
    
    ;; Update incident verification count
    (map-set incidents { incident-id: incident-id }
      (merge incident-data {
        verification-count: (+ (get verification-count incident-data) u1)
      })
    )
    
    ;; Update verifier statistics
    (update-user-stats tx-sender u0 u1)
    
    (ok true)
  )
)

;; Update incident status (authorities only)
(define-public (update-incident-status 
  (incident-id uint) 
  (new-status uint) 
  (notes (optional (string-utf8 1000)))
)
  (let (
    (incident-data (unwrap! (map-get? incidents { incident-id: incident-id }) ERR_INCIDENT_NOT_FOUND))
  )
    ;; Only contract owner or emergency contact can update status
    (asserts! (or (is-eq tx-sender (var-get contract-owner)) 
                  (is-eq tx-sender (var-get emergency-contact))) ERR_NOT_AUTHORIZED)
    (asserts! (is-valid-status new-status) ERR_INVALID_STATUS)
    
    ;; Update incident with new status and notes
    (if (is-eq new-status STATUS_INVESTIGATING)
      (map-set incidents { incident-id: incident-id }
        (merge incident-data {
          status: new-status,
          investigation-notes: notes
        })
      )
      (map-set incidents { incident-id: incident-id }
        (merge incident-data {
          status: new-status,
          resolution-notes: notes
        })
      )
    )
    
    (ok true)
  )
)

;; =================================
;; READ-ONLY FUNCTIONS - DATA RETRIEVAL
;; =================================

;; Get incident details
(define-read-only (get-incident (incident-id uint))
  (map-get? incidents { incident-id: incident-id })
)

;; Get user statistics
(define-read-only (get-user-stats (user principal))
  (map-get? user-stats { user: user })
)

;; Get location incident summary
(define-read-only (get-location-summary (location-id uint))
  (map-get? location-incidents { location-id: location-id })
)

;; Get incident type statistics
(define-read-only (get-incident-type-stats (incident-type (string-ascii 50)))
  (map-get? incident-types { type-name: incident-type })
)

;; Check if user has verified incident
(define-read-only (has-user-verified (incident-id uint) (user principal))
  (is-some (map-get? incident-verifications { incident-id: incident-id, verifier: user }))
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-incidents: (var-get total-incidents),
    next-incident-id: (var-get next-incident-id),
    contract-owner: (var-get contract-owner),
    emergency-contact: (var-get emergency-contact)
  }
)

;; Check if incident is sufficiently verified
(define-read-only (is-sufficiently-verified (incident-id uint))
  (match (map-get? incidents { incident-id: incident-id })
    incident-data (>= (get verification-count incident-data) VERIFICATION_THRESHOLD)
    false
  )
)

;; =================================
;; ADMIN FUNCTIONS
;; =================================

;; Set emergency contact
(define-public (set-emergency-contact (new-contact principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    (var-set emergency-contact new-contact)
    (ok true)
  )
)

;; Transfer ownership
(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; title: incident-reporter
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

