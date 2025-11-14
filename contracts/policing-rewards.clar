;; Tokenized Community Policing Program
;; A decentralized incentive system for community safety participation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-expired (err u106))
(define-constant err-not-validator (err u107))
(define-constant err-already-validated (err u108))
(define-constant err-invalid-severity (err u109))
(define-constant err-invalid-duration (err u110))
(define-constant err-reputation-too-low (err u111))
(define-constant err-suspended (err u112))
(define-constant err-already-claimed (err u113))

;; Report severity levels
(define-constant severity-low u1)
(define-constant severity-medium u2)
(define-constant severity-high u3)
(define-constant severity-critical u4)

;; Report status codes
(define-constant status-pending u1)
(define-constant status-under-review u2)
(define-constant status-approved u3)
(define-constant status-rejected u4)

;; Reward amounts in micro-tokens
(define-constant base-report-reward u1000000)
(define-constant base-patrol-reward u500000)
(define-constant validator-fee u50000)

;; Reputation thresholds
(define-constant reputation-trusted u100)
(define-constant reputation-veteran u500)
(define-constant reputation-guardian u1000)

;; Time periods (in blocks)
(define-constant claim-expiration-period u4320) ;; ~30 days
(define-constant suspension-period u1440) ;; ~10 days

;; Data Variables
(define-data-var report-nonce uint u0)
(define-data-var patrol-nonce uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var contract-paused bool false)
(define-data-var required-validations uint u2)
(define-data-var max-supply uint u1000000000000)

;; Data Maps

;; Security Reports
(define-map security-reports
  uint
  {
    reporter: principal,
    severity: uint,
    location-hash: (string-ascii 64),
    description-hash: (string-ascii 64),
    evidence-hash: (string-ascii 64),
    submitted-at: uint,
    status: uint,
    validation-count: uint,
    reward-amount: uint,
    claimed: bool
  }
)

;; Patrol Sessions
(define-map patrol-sessions
  uint
  {
    volunteer: principal,
    duration-minutes: uint,
    area-hash: (string-ascii 64),
    checkpoint-hash: (string-ascii 64),
    started-at: uint,
    completed-at: uint,
    verified: bool,
    reward-amount: uint,
    claimed: bool
  }
)

;; Participant Profiles
(define-map participants
  principal
  {
    reputation-score: uint,
    reports-submitted: uint,
    reports-approved: uint,
    patrols-completed: uint,
    total-earned: uint,
    registered-at: uint,
    suspended-until: uint,
    is-active: bool
  }
)

;; Validators
(define-map validators
  principal
  {
    approved-count: uint,
    rejected-count: uint,
    fees-earned: uint,
    active: bool,
    assigned-at: uint
  }
)

;; Report Validations Tracking
(define-map report-validations
  { report-id: uint, validator: principal }
  { approved: bool, validated-at: uint }
)

;; Patrol Verifications
(define-map patrol-verifications
  { patrol-id: uint, validator: principal }
  { verified: bool, verified-at: uint }
)

;; Pending Rewards
(define-map pending-rewards
  principal
  uint
)

;; Read-Only Functions

(define-read-only (get-security-report (report-id uint))
  (map-get? security-reports report-id)
)

(define-read-only (get-patrol-session (patrol-id uint))
  (map-get? patrol-sessions patrol-id)
)

(define-read-only (get-participant (participant principal))
  (map-get? participants participant)
)

(define-read-only (get-validator (validator principal))
  (map-get? validators validator)
)

(define-read-only (get-report-validation (report-id uint) (validator principal))
  (map-get? report-validations { report-id: report-id, validator: validator })
)

(define-read-only (get-pending-rewards (participant principal))
  (default-to u0 (map-get? pending-rewards participant))
)

(define-read-only (get-contract-stats)
  {
    total-reports: (var-get report-nonce),
    total-patrols: (var-get patrol-nonce),
    total-distributed: (var-get total-rewards-distributed),
    is-paused: (var-get contract-paused),
    required-validations: (var-get required-validations)
  }
)

(define-read-only (is-validator (address principal))
  (match (map-get? validators address)
    validator (get active validator)
    false
  )
)

(define-read-only (calculate-report-reward (severity uint) (reputation uint))
  (let
    (
      (base-amount (* base-report-reward severity))
      (multiplier (if (>= reputation reputation-guardian)
                    u150
                    (if (>= reputation reputation-veteran)
                      u125
                      (if (>= reputation reputation-trusted)
                        u110
                        u100))))
    )
    (/ (* base-amount multiplier) u100)
  )
)

(define-read-only (calculate-patrol-reward (duration uint) (reputation uint))
  (let
    (
      (base-amount (* base-patrol-reward (/ duration u30)))
      (multiplier (if (>= reputation reputation-guardian)
                    u150
                    (if (>= reputation reputation-veteran)
                      u125
                      (if (>= reputation reputation-trusted)
                        u110
                        u100))))
    )
    (/ (* base-amount multiplier) u100)
  )
)

;; Private Functions

(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (check-not-suspended (participant principal))
  (match (map-get? participants participant)
    profile (or 
              (is-eq (get suspended-until profile) u0)
              (> stacks-block-height (get suspended-until profile)))
    true
  )
)

(define-private (increment-reputation (participant principal) (amount uint))
  (match (map-get? participants participant)
    profile
      (map-set participants participant
        (merge profile { reputation-score: (+ (get reputation-score profile) amount) })
      )
    false
  )
)

(define-private (decrement-reputation (participant principal) (amount uint))
  (match (map-get? participants participant)
    profile
      (let
        (
          (current-rep (get reputation-score profile))
          (new-rep (if (> current-rep amount) (- current-rep amount) u0))
        )
        (map-set participants participant
          (merge profile { reputation-score: new-rep })
        )
      )
    false
  )
)

;; Public Functions

;; Participant Registration
(define-public (register-participant)
  (let
    (
      (participant tx-sender)
    )
    (asserts! (is-none (map-get? participants participant)) err-already-exists)
    (ok (map-set participants participant
      {
        reputation-score: u0,
        reports-submitted: u0,
        reports-approved: u0,
        patrols-completed: u0,
        total-earned: u0,
        registered-at: stacks-block-height,
        suspended-until: u0,
        is-active: true
      }
    ))
  )
)

;; Submit Security Report
(define-public (submit-security-report 
    (severity uint)
    (location-hash (string-ascii 64))
    (description-hash (string-ascii 64))
    (evidence-hash (string-ascii 64)))
  (let
    (
      (report-id (+ (var-get report-nonce) u1))
      (reporter tx-sender)
      (participant-data (unwrap! (map-get? participants reporter) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (check-not-suspended reporter) err-suspended)
    (asserts! (<= severity severity-critical) err-invalid-severity)
    (asserts! (>= severity severity-low) err-invalid-severity)
    
    (map-set security-reports report-id
      {
        reporter: reporter,
        severity: severity,
        location-hash: location-hash,
        description-hash: description-hash,
        evidence-hash: evidence-hash,
        submitted-at: stacks-block-height,
        status: status-pending,
        validation-count: u0,
        reward-amount: (calculate-report-reward severity (get reputation-score participant-data)),
        claimed: false
      }
    )
    
    (map-set participants reporter
      (merge participant-data 
        { reports-submitted: (+ (get reports-submitted participant-data) u1) }
      )
    )
    
    (var-set report-nonce report-id)
    (ok report-id)
  )
)

;; Register Patrol Session
(define-public (register-patrol-session
    (duration-minutes uint)
    (area-hash (string-ascii 64))
    (checkpoint-hash (string-ascii 64)))
  (let
    (
      (patrol-id (+ (var-get patrol-nonce) u1))
      (volunteer tx-sender)
      (participant-data (unwrap! (map-get? participants volunteer) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (check-not-suspended volunteer) err-suspended)
    (asserts! (>= duration-minutes u15) err-invalid-duration)
    
    (map-set patrol-sessions patrol-id
      {
        volunteer: volunteer,
        duration-minutes: duration-minutes,
        area-hash: area-hash,
        checkpoint-hash: checkpoint-hash,
        started-at: stacks-block-height,
        completed-at: (+ stacks-block-height (/ duration-minutes u10)),
        verified: false,
        reward-amount: (calculate-patrol-reward duration-minutes (get reputation-score participant-data)),
        claimed: false
      }
    )
    
    (var-set patrol-nonce patrol-id)
    (ok patrol-id)
  )
)

;; Validate Security Report
(define-public (validate-report (report-id uint) (approve bool))
  (let
    (
      (validator tx-sender)
      (report-data (unwrap! (map-get? security-reports report-id) err-not-found))
      (validator-data (unwrap! (map-get? validators validator) err-not-validator))
      (validation-key { report-id: report-id, validator: validator })
    )
    (asserts! (get active validator-data) err-unauthorized)
    (asserts! (is-none (map-get? report-validations validation-key)) err-already-validated)
    (asserts! (is-eq (get status report-data) status-pending) err-invalid-status)
    
    (map-set report-validations validation-key
      { approved: approve, validated-at: stacks-block-height }
    )
    
    (let
      (
        (new-validation-count (+ (get validation-count report-data) u1))
        (new-status (if (and approve (>= new-validation-count (var-get required-validations)))
                      status-approved
                      (if (not approve)
                        status-rejected
                        status-under-review)))
      )
      (map-set security-reports report-id
        (merge report-data 
          { 
            validation-count: new-validation-count,
            status: new-status
          }
        )
      )
      
      (if (is-eq new-status status-approved)
        (begin
          (increment-reputation (get reporter report-data) u10)
          (match (map-get? participants (get reporter report-data))
            profile
              (map-set participants (get reporter report-data)
                (merge profile { reports-approved: (+ (get reports-approved profile) u1) })
              )
            false
          )
        )
        (if (is-eq new-status status-rejected)
          (decrement-reputation (get reporter report-data) u5)
          false
        )
      )
      
      (map-set validators validator
        (merge validator-data
          {
            approved-count: (if approve (+ (get approved-count validator-data) u1) (get approved-count validator-data)),
            rejected-count: (if approve (get rejected-count validator-data) (+ (get rejected-count validator-data) u1)),
            fees-earned: (+ (get fees-earned validator-data) validator-fee)
          }
        )
      )
      
      (ok new-status)
    )
  )
)

;; Verify Patrol Session
(define-public (verify-patrol (patrol-id uint) (verified bool))
  (let
    (
      (validator tx-sender)
      (patrol-data (unwrap! (map-get? patrol-sessions patrol-id) err-not-found))
      (validator-data (unwrap! (map-get? validators validator) err-not-validator))
    )
    (asserts! (get active validator-data) err-unauthorized)
    (asserts! (not (get verified patrol-data)) err-already-validated)
    
    (map-set patrol-sessions patrol-id
      (merge patrol-data { verified: verified })
    )
    
    (if verified
      (begin
        (increment-reputation (get volunteer patrol-data) u5)
        (match (map-get? participants (get volunteer patrol-data))
          profile
            (map-set participants (get volunteer patrol-data)
              (merge profile { patrols-completed: (+ (get patrols-completed profile) u1) })
            )
          false
        )
      )
      (decrement-reputation (get volunteer patrol-data) u3)
    )
    
    (ok verified)
  )
)

;; Claim Report Reward
(define-public (claim-report-reward (report-id uint))
  (let
    (
      (report-data (unwrap! (map-get? security-reports report-id) err-not-found))
      (claimer tx-sender)
    )
    (asserts! (is-eq claimer (get reporter report-data)) err-unauthorized)
    (asserts! (is-eq (get status report-data) status-approved) err-invalid-status)
    (asserts! (not (get claimed report-data)) err-already-claimed)
    (asserts! (<= (- stacks-block-height (get submitted-at report-data)) claim-expiration-period) err-expired)
    
    (map-set security-reports report-id
      (merge report-data { claimed: true })
    )
    
    (match (map-get? participants claimer)
      profile
        (map-set participants claimer
          (merge profile { total-earned: (+ (get total-earned profile) (get reward-amount report-data)) })
        )
      false
    )
    
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) (get reward-amount report-data)))
    
    (ok (get reward-amount report-data))
  )
)

;; Claim Patrol Reward
(define-public (claim-patrol-reward (patrol-id uint))
  (let
    (
      (patrol-data (unwrap! (map-get? patrol-sessions patrol-id) err-not-found))
      (claimer tx-sender)
    )
    (asserts! (is-eq claimer (get volunteer patrol-data)) err-unauthorized)
    (asserts! (get verified patrol-data) err-invalid-status)
    (asserts! (not (get claimed patrol-data)) err-already-claimed)
    (asserts! (>= stacks-block-height (get completed-at patrol-data)) err-invalid-status)
    
    (map-set patrol-sessions patrol-id
      (merge patrol-data { claimed: true })
    )
    
    (match (map-get? participants claimer)
      profile
        (map-set participants claimer
          (merge profile { total-earned: (+ (get total-earned profile) (get reward-amount patrol-data)) })
        )
      false
    )
    
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) (get reward-amount patrol-data)))
    
    (ok (get reward-amount patrol-data))
  )
)

;; Admin Functions

(define-public (add-validator (new-validator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-none (map-get? validators new-validator)) err-already-exists)
    (ok (map-set validators new-validator
      {
        approved-count: u0,
        rejected-count: u0,
        fees-earned: u0,
        active: true,
        assigned-at: stacks-block-height
      }
    ))
  )
)

(define-public (remove-validator (validator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (match (map-get? validators validator)
      validator-data
        (ok (map-set validators validator (merge validator-data { active: false })))
      err-not-found
    )
  )
)

(define-public (suspend-participant (participant principal) (blocks uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (match (map-get? participants participant)
      profile
        (ok (map-set participants participant
          (merge profile { suspended-until: (+ stacks-block-height blocks) })
        ))
      err-not-found
    )
  )
)

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (var-set contract-paused (not (var-get contract-paused))))
  )
)

(define-public (set-required-validations (amount uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (var-set required-validations amount))
  )
)

;; title: policing-rewards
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

