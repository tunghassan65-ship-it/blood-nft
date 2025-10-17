;; title: blood-registry
;; version: 1.0.0
;; summary: Core contract managing blood donations, testing, and verification records for BloodNFT
;; description: Handles donor registration, blood unit tracking, multi-stage testing workflow, and medical verification

;; ===== CONSTANTS =====
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-UNAUTHORIZED (err u102))
(define-constant ERR-INVALID-INPUT (err u103))
(define-constant ERR-ALREADY-EXISTS (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-EXPIRED (err u106))
(define-constant ERR-NOT-VERIFIED (err u107))
(define-constant ERR-FACILITY-NOT-AUTHORIZED (err u108))
(define-constant ERR-ALREADY-USED (err u109))

;; Blood unit statuses
(define-constant STATUS-COLLECTED "COLLECTED")
(define-constant STATUS-TESTING "TESTING")
(define-constant STATUS-VERIFIED "VERIFIED")
(define-constant STATUS-REJECTED "REJECTED")
(define-constant STATUS-EXPIRED "EXPIRED")
(define-constant STATUS-USED "USED")

;; Testing stages
(define-constant TEST-SCREENING "SCREENING")
(define-constant TEST-TYPING "TYPING")
(define-constant TEST-PATHOGEN "PATHOGEN")
(define-constant TEST-COMPATIBILITY "COMPATIBILITY")

;; Blood types
(define-constant BLOOD-TYPE-A-POS "A+")
(define-constant BLOOD-TYPE-A-NEG "A-")
(define-constant BLOOD-TYPE-B-POS "B+")
(define-constant BLOOD-TYPE-B-NEG "B-")
(define-constant BLOOD-TYPE-AB-POS "AB+")
(define-constant BLOOD-TYPE-AB-NEG "AB-")
(define-constant BLOOD-TYPE-O-POS "O+")
(define-constant BLOOD-TYPE-O-NEG "O-")

;; Time constants (in blocks)
(define-constant BLOOD-SHELF-LIFE u6048) ;; ~42 days
(define-constant TESTING-DEADLINE u432)  ;; ~3 days

;; ===== DATA VARIABLES =====
(define-data-var blood-unit-counter uint u0)
(define-data-var donor-counter uint u0)
(define-data-var total-verified-units uint u0)
(define-data-var system-active bool true)

;; ===== DATA MAPS =====
;; Donor registration and consent
(define-map donors
  uint ;; donor-id
  {
    consent-given: bool,
    registration-date: uint,
    last-donation: uint,
    total-donations: uint,
    is-active: bool,
    risk-category: (string-ascii 20) ;; "LOW", "MEDIUM", "HIGH", "DEFERRED"
  }
)

;; Blood unit records
(define-map blood-units
  uint ;; unit-id
  {
    donor-id: uint,
    collection-facility: principal,
    collection-date: uint,
    expiration-date: uint,
    blood-type: (string-ascii 10),
    volume-ml: uint,
    status: (string-ascii 20),
    lot-number: (string-ascii 50),
    is-emergency-priority: bool
  }
)

;; Testing records
(define-map test-records
  { unit-id: uint, test-type: (string-ascii 20) }
  {
    result: bool, ;; true = passed, false = failed
    test-date: uint,
    testing-facility: principal,
    verified-by: principal,
    notes: (string-ascii 200)
  }
)

;; Medical facility authorization
(define-map authorized-facilities
  principal
  {
    facility-name: (string-ascii 100),
    facility-type: (string-ascii 50), ;; "COLLECTION", "TESTING", "HOSPITAL", "BLOOD_BANK"
    authorization-date: uint,
    is-active: bool,
    can-collect: bool,
    can-test: bool,
    can-verify: bool
  }
)

;; Medical professional authorization
(define-map authorized-medical-staff
  principal
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    specialization: (string-ascii 50),
    facility: principal,
    authorization-date: uint,
    is-active: bool
  }
)

;; Usage tracking
(define-map usage-records
  uint ;; unit-id
  {
    used-by-facility: principal,
    used-by-professional: principal,
    usage-date: uint,
    patient-id-hash: (buff 32), ;; Anonymized patient identifier
    procedure-type: (string-ascii 50)
  }
)

;; Emergency blood requests
(define-map emergency-requests
  uint ;; request-id
  {
    requesting-facility: principal,
    blood-type-needed: (string-ascii 10),
    units-needed: uint,
    priority-level: uint, ;; 1-5 scale
    request-date: uint,
    fulfilled: bool
  }
)

(define-data-var emergency-request-counter uint u0)

;; ===== DONOR MANAGEMENT FUNCTIONS =====
;; Register new donor with consent
(define-public (register-donor (consent-given bool) (risk-category (string-ascii 20)))
  (let (
    (donor-id (+ (var-get donor-counter) u1))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! consent-given ERR-UNAUTHORIZED)
    
    (map-set donors donor-id {
      consent-given: consent-given,
      registration-date: stacks-block-height,
      last-donation: u0,
      total-donations: u0,
      is-active: true,
      risk-category: risk-category
    })
    
    (var-set donor-counter donor-id)
    (ok donor-id)
  )
)

;; Update donor status
(define-public (update-donor-status (donor-id uint) (is-active bool) (risk-category (string-ascii 20)))
  (let (
    (donor (unwrap! (map-get? donors donor-id) ERR-NOT-FOUND))
    (facility (unwrap! (map-get? authorized-facilities tx-sender) ERR-FACILITY-NOT-AUTHORIZED))
  )
    (asserts! (get is-active facility) ERR-FACILITY-NOT-AUTHORIZED)
    (asserts! (get can-collect facility) ERR-UNAUTHORIZED)
    
    (map-set donors donor-id
      (merge donor {
        is-active: is-active,
        risk-category: risk-category
      })
    )
    (ok true)
  )
)

;; ===== BLOOD COLLECTION FUNCTIONS =====
;; Record blood donation
(define-public (collect-blood-unit
  (donor-id uint)
  (blood-type (string-ascii 10))
  (volume-ml uint)
  (lot-number (string-ascii 50))
  (is-emergency bool)
  )
  (let (
    (unit-id (+ (var-get blood-unit-counter) u1))
    (donor (unwrap! (map-get? donors donor-id) ERR-NOT-FOUND))
    (facility (unwrap! (map-get? authorized-facilities tx-sender) ERR-FACILITY-NOT-AUTHORIZED))
    (expiration-date (+ stacks-block-height BLOOD-SHELF-LIFE))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (get is-active donor) ERR-UNAUTHORIZED)
    (asserts! (get consent-given donor) ERR-UNAUTHORIZED)
    (asserts! (get is-active facility) ERR-FACILITY-NOT-AUTHORIZED)
    (asserts! (get can-collect facility) ERR-UNAUTHORIZED)
    (asserts! (> volume-ml u0) ERR-INVALID-INPUT)
    
    ;; Create blood unit record
    (map-set blood-units unit-id {
      donor-id: donor-id,
      collection-facility: tx-sender,
      collection-date: stacks-block-height,
      expiration-date: expiration-date,
      blood-type: blood-type,
      volume-ml: volume-ml,
      status: STATUS-COLLECTED,
      lot-number: lot-number,
      is-emergency-priority: is-emergency
    })
    
    ;; Update donor record
    (map-set donors donor-id
      (merge donor {
        last-donation: stacks-block-height,
        total-donations: (+ (get total-donations donor) u1)
      })
    )
    
    (var-set blood-unit-counter unit-id)
    (ok unit-id)
  )
)

;; ===== TESTING FUNCTIONS =====
;; Submit test results
(define-public (submit-test-result
  (unit-id uint)
  (test-type (string-ascii 20))
  (result bool)
  (notes (string-ascii 200))
  )
  (let (
    (unit (unwrap! (map-get? blood-units unit-id) ERR-NOT-FOUND))
    (facility (unwrap! (map-get? authorized-facilities tx-sender) ERR-FACILITY-NOT-AUTHORIZED))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (get is-active facility) ERR-FACILITY-NOT-AUTHORIZED)
    (asserts! (get can-test facility) ERR-UNAUTHORIZED)
    (asserts! (< stacks-block-height (get expiration-date unit)) ERR-EXPIRED)
    (asserts! (is-none (map-get? test-records { unit-id: unit-id, test-type: test-type })) ERR-ALREADY-EXISTS)
    
    ;; Record test result
    (map-set test-records { unit-id: unit-id, test-type: test-type } {
      result: result,
      test-date: stacks-block-height,
      testing-facility: tx-sender,
      verified-by: tx-sender,
      notes: notes
    })
    
    ;; Update unit status to testing if this is the first test
    (if (is-eq (get status unit) STATUS-COLLECTED)
      (map-set blood-units unit-id
        (merge unit { status: STATUS-TESTING })
      )
      true
    )
    
    ;; If any test fails, mark unit as rejected
    (if (not result)
      (map-set blood-units unit-id
        (merge unit { status: STATUS-REJECTED })
      )
      true
    )
    
    (ok true)
  )
)

;; Verify blood unit (requires all tests to pass)
(define-public (verify-blood-unit (unit-id uint))
  (let (
    (unit (unwrap! (map-get? blood-units unit-id) ERR-NOT-FOUND))
    (medical-staff (unwrap! (map-get? authorized-medical-staff tx-sender) ERR-UNAUTHORIZED))
    (all-tests-passed (and
      (default-to false (get result (map-get? test-records { unit-id: unit-id, test-type: TEST-SCREENING })))
      (default-to false (get result (map-get? test-records { unit-id: unit-id, test-type: TEST-TYPING })))
      (default-to false (get result (map-get? test-records { unit-id: unit-id, test-type: TEST-PATHOGEN })))
      (default-to false (get result (map-get? test-records { unit-id: unit-id, test-type: TEST-COMPATIBILITY })))
    ))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (get is-active medical-staff) ERR-UNAUTHORIZED)
    (asserts! (< stacks-block-height (get expiration-date unit)) ERR-EXPIRED)
    (asserts! all-tests-passed ERR-NOT-VERIFIED)
    
    ;; Mark unit as verified
    (map-set blood-units unit-id
      (merge unit { status: STATUS-VERIFIED })
    )
    
    (var-set total-verified-units (+ (var-get total-verified-units) u1))
    (ok true)
  )
)

;; ===== USAGE FUNCTIONS =====
;; Record blood unit usage
(define-public (record-usage
  (unit-id uint)
  (patient-id-hash (buff 32))
  (procedure-type (string-ascii 50))
  )
  (let (
    (unit (unwrap! (map-get? blood-units unit-id) ERR-NOT-FOUND))
    (facility (unwrap! (map-get? authorized-facilities tx-sender) ERR-FACILITY-NOT-AUTHORIZED))
    (medical-staff (unwrap! (map-get? authorized-medical-staff tx-sender) ERR-UNAUTHORIZED))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status unit) STATUS-VERIFIED) ERR-NOT-VERIFIED)
    (asserts! (< stacks-block-height (get expiration-date unit)) ERR-EXPIRED)
    (asserts! (get is-active facility) ERR-FACILITY-NOT-AUTHORIZED)
    (asserts! (get is-active medical-staff) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? usage-records unit-id)) ERR-ALREADY-USED)
    
    ;; Record usage
    (map-set usage-records unit-id {
      used-by-facility: tx-sender,
      used-by-professional: tx-sender,
      usage-date: stacks-block-height,
      patient-id-hash: patient-id-hash,
      procedure-type: procedure-type
    })
    
    ;; Mark unit as used
    (map-set blood-units unit-id
      (merge unit { status: STATUS-USED })
    )
    
    (ok true)
  )
)

;; ===== EMERGENCY FUNCTIONS =====
;; Create emergency blood request
(define-public (create-emergency-request
  (blood-type (string-ascii 10))
  (units-needed uint)
  (priority-level uint)
  )
  (let (
    (request-id (+ (var-get emergency-request-counter) u1))
    (facility (unwrap! (map-get? authorized-facilities tx-sender) ERR-FACILITY-NOT-AUTHORIZED))
  )
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (get is-active facility) ERR-FACILITY-NOT-AUTHORIZED)
    (asserts! (> units-needed u0) ERR-INVALID-INPUT)
    (asserts! (and (>= priority-level u1) (<= priority-level u5)) ERR-INVALID-INPUT)
    
    (map-set emergency-requests request-id {
      requesting-facility: tx-sender,
      blood-type-needed: blood-type,
      units-needed: units-needed,
      priority-level: priority-level,
      request-date: stacks-block-height,
      fulfilled: false
    })
    
    (var-set emergency-request-counter request-id)
    (ok request-id)
  )
)

;; ===== FACILITY MANAGEMENT FUNCTIONS =====
;; Authorize medical facility
(define-public (authorize-facility
  (facility principal)
  (facility-name (string-ascii 100))
  (facility-type (string-ascii 50))
  (can-collect bool)
  (can-test bool)
  (can-verify bool)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set authorized-facilities facility {
      facility-name: facility-name,
      facility-type: facility-type,
      authorization-date: stacks-block-height,
      is-active: true,
      can-collect: can-collect,
      can-test: can-test,
      can-verify: can-verify
    })
    (ok true)
  )
)

;; Authorize medical professional
(define-public (authorize-medical-staff
  (staff principal)
  (name (string-ascii 100))
  (license-number (string-ascii 50))
  (specialization (string-ascii 50))
  (facility principal)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set authorized-medical-staff staff {
      name: name,
      license-number: license-number,
      specialization: specialization,
      facility: facility,
      authorization-date: stacks-block-height,
      is-active: true
    })
    (ok true)
  )
)

;; ===== ADMIN FUNCTIONS =====
;; Toggle system status
(define-public (toggle-system-status)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set system-active (not (var-get system-active)))
    (ok (var-get system-active))
  )
)

;; ===== READ-ONLY FUNCTIONS =====
;; Get donor information
(define-read-only (get-donor-info (donor-id uint))
  (map-get? donors donor-id)
)

;; Get blood unit information
(define-read-only (get-blood-unit-info (unit-id uint))
  (map-get? blood-units unit-id)
)

;; Get test result
(define-read-only (get-test-result (unit-id uint) (test-type (string-ascii 20)))
  (map-get? test-records { unit-id: unit-id, test-type: test-type })
)

;; Check if blood unit is fully verified
(define-read-only (is-blood-unit-verified (unit-id uint))
  (match (map-get? blood-units unit-id)
    unit (is-eq (get status unit) STATUS-VERIFIED)
    false
  )
)

;; Get available blood units by type
(define-read-only (get-available-units-count (blood-type (string-ascii 10)))
  ;; This would require iteration in a real implementation
  ;; For now, return total verified units as placeholder
  (var-get total-verified-units)
)

;; Get facility authorization
(define-read-only (get-facility-info (facility principal))
  (map-get? authorized-facilities facility)
)

;; Get medical staff authorization
(define-read-only (get-medical-staff-info (staff principal))
  (map-get? authorized-medical-staff staff)
)

;; Get usage record
(define-read-only (get-usage-record (unit-id uint))
  (map-get? usage-records unit-id)
)

;; Get emergency request
(define-read-only (get-emergency-request (request-id uint))
  (map-get? emergency-requests request-id)
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-donors: (var-get donor-counter),
    total-blood-units: (var-get blood-unit-counter),
    total-verified-units: (var-get total-verified-units),
    emergency-requests: (var-get emergency-request-counter),
    system-active: (var-get system-active)
  }
)

;; Check if system is active
(define-read-only (is-system-active)
  (var-get system-active)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

