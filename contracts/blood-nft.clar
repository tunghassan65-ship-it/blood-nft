;; title: blood-nft
;; version: 1.0.0
;; summary: NFT contract for tokenizing verified safe blood units with comprehensive metadata
;; description: Creates unique NFTs for verified blood units with metadata, transfer restrictions, and usage tracking

;; ===== NFT DEFINITION =====
(define-non-fungible-token blood-unit uint)

;; ===== CONSTANTS =====
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-UNAUTHORIZED (err u202))
(define-constant ERR-INVALID-INPUT (err u203))
(define-constant ERR-ALREADY-MINTED (err u204))
(define-constant ERR-NOT-VERIFIED (err u205))
(define-constant ERR-EXPIRED (err u206))
(define-constant ERR-FACILITY-NOT-AUTHORIZED (err u207))
(define-constant ERR-ALREADY-TRANSFERRED (err u208))
(define-constant ERR-INVALID-RECIPIENT (err u209))

;; NFT Transfer restrictions
(define-constant TRANSFER-NONE "NONE")           ;; No transfers allowed
(define-constant TRANSFER-MEDICAL-ONLY "MEDICAL") ;; Only to authorized medical facilities
(define-constant TRANSFER-UNRESTRICTED "OPEN")   ;; Open transfers (for expired/rejected units)

;; ===== DATA VARIABLES =====
(define-data-var nft-counter uint u0)
(define-data-var total-minted uint u0)
(define-data-var total-transferred uint u0)
(define-data-var contract-active bool true)

;; ===== DATA MAPS =====
;; NFT metadata
(define-map nft-metadata
  uint ;; token-id
  {
    blood-unit-id: uint,
    blood-type: (string-ascii 10),
    collection-date: uint,
    expiration-date: uint,
    volume-ml: uint,
    lot-number: (string-ascii 50),
    collection-facility: principal,
    verification-date: uint,
    verified-by: principal,
    status: (string-ascii 20),
    is-emergency-priority: bool,
    mint-date: uint
  }
)

;; Transfer history
(define-map transfer-history
  { token-id: uint, transfer-index: uint }
  {
    from: (optional principal),
    to: principal,
    transfer-date: uint,
    transfer-reason: (string-ascii 100),
    authorized-by: principal
  }
)

;; Track transfer count per NFT
(define-map transfer-counts
  uint ;; token-id
  uint ;; number of transfers
)

;; Usage records for NFTs
(define-map nft-usage
  uint ;; token-id
  {
    used-date: uint,
    used-by-facility: principal,
    used-by-professional: principal,
    patient-id-hash: (buff 32),
    procedure-type: (string-ascii 50),
    outcome: (string-ascii 20) ;; "SUCCESS", "ADVERSE", "PENDING"
  }
)

;; Authorized facilities for NFT transfers
(define-map authorized-recipients
  principal
  {
    facility-name: (string-ascii 100),
    facility-type: (string-ascii 50),
    authorization-date: uint,
    is-active: bool,
    can-receive-nfts: bool
  }
)

;; Batch tracking
(define-map batch-info
  (string-ascii 50) ;; lot-number
  {
    batch-date: uint,
    collection-facility: principal,
    total-units: uint,
    verified-units: uint,
    rejected-units: uint
  }
)

;; ===== MINTING FUNCTIONS =====
;; Mint NFT for verified blood unit
(define-public (mint-blood-nft
  (blood-unit-id uint)
  (blood-type (string-ascii 10))
  (collection-date uint)
  (expiration-date uint)
  (volume-ml uint)
  (lot-number (string-ascii 50))
  (collection-facility principal)
  (is-emergency bool)
  (recipient principal)
  )
  (let (
    (token-id (+ (var-get nft-counter) u1))
  )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (> blood-unit-id u0) ERR-INVALID-INPUT)
    (asserts! (> volume-ml u0) ERR-INVALID-INPUT)
    (asserts! (> expiration-date collection-date) ERR-INVALID-INPUT)
    
    ;; Check if NFT already exists for this blood unit (simplified check)
    ;; In a real implementation, you'd maintain a reverse mapping
    (asserts! (> blood-unit-id u0) ERR-INVALID-INPUT)
    
    ;; Mint the NFT
    (try! (nft-mint? blood-unit token-id recipient))
    
    ;; Store metadata
    (map-set nft-metadata token-id {
      blood-unit-id: blood-unit-id,
      blood-type: blood-type,
      collection-date: collection-date,
      expiration-date: expiration-date,
      volume-ml: volume-ml,
      lot-number: lot-number,
      collection-facility: collection-facility,
      verification-date: stacks-block-height,
      verified-by: tx-sender,
      status: "VERIFIED",
      is-emergency-priority: is-emergency,
      mint-date: stacks-block-height
    })
    
    ;; Initialize transfer count
    (map-set transfer-counts token-id u0)
    
    ;; Record initial "transfer" (minting)
    (map-set transfer-history
      { token-id: token-id, transfer-index: u0 }
      {
        from: none,
        to: recipient,
        transfer-date: stacks-block-height,
        transfer-reason: "MINTED",
        authorized-by: tx-sender
      }
    )
    
    ;; Update counters
    (var-set nft-counter token-id)
    (var-set total-minted (+ (var-get total-minted) u1))
    
    ;; Update batch info
    (match (map-get? batch-info lot-number)
      batch
      (map-set batch-info lot-number
        (merge batch {
          verified-units: (+ (get verified-units batch) u1)
        })
      )
      ;; Create new batch record
      (map-set batch-info lot-number {
        batch-date: collection-date,
        collection-facility: collection-facility,
        total-units: u1,
        verified-units: u1,
        rejected-units: u0
      })
    )
    
    (ok token-id)
  )
)

;; ===== TRANSFER FUNCTIONS =====
;; Transfer NFT with restrictions
(define-public (transfer-blood-nft
  (token-id uint)
  (recipient principal)
  (transfer-reason (string-ascii 100))
  )
  (let (
    (owner (unwrap! (nft-get-owner? blood-unit token-id) ERR-NOT-FOUND))
    (metadata (unwrap! (map-get? nft-metadata token-id) ERR-NOT-FOUND))
    (recipient-auth (unwrap! (map-get? authorized-recipients recipient) ERR-INVALID-RECIPIENT))
    (current-transfer-count (default-to u0 (map-get? transfer-counts token-id)))
  )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (is-eq tx-sender owner) ERR-UNAUTHORIZED)
    (asserts! (get is-active recipient-auth) ERR-INVALID-RECIPIENT)
    (asserts! (get can-receive-nfts recipient-auth) ERR-INVALID-RECIPIENT)
    (asserts! (< stacks-block-height (get expiration-date metadata)) ERR-EXPIRED)
    
    ;; Perform the transfer
    (try! (nft-transfer? blood-unit token-id owner recipient))
    
    ;; Record transfer history
    (let (
      (transfer-index (+ current-transfer-count u1))
    )
      (map-set transfer-history
        { token-id: token-id, transfer-index: transfer-index }
        {
          from: (some owner),
          to: recipient,
          transfer-date: stacks-block-height,
          transfer-reason: transfer-reason,
          authorized-by: tx-sender
        }
      )
      
      ;; Update transfer count
      (map-set transfer-counts token-id transfer-index)
    )
    
    (var-set total-transferred (+ (var-get total-transferred) u1))
    (ok true)
  )
)

;; ===== USAGE TRACKING FUNCTIONS =====
;; Record NFT usage in medical procedure
(define-public (record-nft-usage
  (token-id uint)
  (patient-id-hash (buff 32))
  (procedure-type (string-ascii 50))
  )
  (let (
    (owner (unwrap! (nft-get-owner? blood-unit token-id) ERR-NOT-FOUND))
    (metadata (unwrap! (map-get? nft-metadata token-id) ERR-NOT-FOUND))
    (facility-auth (unwrap! (map-get? authorized-recipients owner) ERR-FACILITY-NOT-AUTHORIZED))
  )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (is-eq tx-sender owner) ERR-UNAUTHORIZED)
    (asserts! (get is-active facility-auth) ERR-FACILITY-NOT-AUTHORIZED)
    (asserts! (< stacks-block-height (get expiration-date metadata)) ERR-EXPIRED)
    (asserts! (is-none (map-get? nft-usage token-id)) ERR-ALREADY-TRANSFERRED) ;; Already used
    
    ;; Record usage
    (map-set nft-usage token-id {
      used-date: stacks-block-height,
      used-by-facility: owner,
      used-by-professional: tx-sender,
      patient-id-hash: patient-id-hash,
      procedure-type: procedure-type,
      outcome: "PENDING"
    })
    
    ;; Update metadata status
    (map-set nft-metadata token-id
      (merge metadata { status: "USED" })
    )
    
    (ok true)
  )
)

;; Update usage outcome
(define-public (update-usage-outcome
  (token-id uint)
  (outcome (string-ascii 20))
  )
  (let (
    (usage (unwrap! (map-get? nft-usage token-id) ERR-NOT-FOUND))
    (facility-auth (unwrap! (map-get? authorized-recipients tx-sender) ERR-FACILITY-NOT-AUTHORIZED))
  )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (get is-active facility-auth) ERR-FACILITY-NOT-AUTHORIZED)
    (asserts! (is-eq tx-sender (get used-by-facility usage)) ERR-UNAUTHORIZED)
    
    (map-set nft-usage token-id
      (merge usage { outcome: outcome })
    )
    (ok true)
  )
)

;; ===== AUTHORIZATION FUNCTIONS =====
;; Authorize facility to receive NFTs
(define-public (authorize-recipient
  (facility principal)
  (facility-name (string-ascii 100))
  (facility-type (string-ascii 50))
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set authorized-recipients facility {
      facility-name: facility-name,
      facility-type: facility-type,
      authorization-date: stacks-block-height,
      is-active: true,
      can-receive-nfts: true
    })
    (ok true)
  )
)

;; Revoke facility authorization
(define-public (revoke-recipient-authorization (facility principal))
  (let (
    (auth (unwrap! (map-get? authorized-recipients facility) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set authorized-recipients facility
      (merge auth { is-active: false, can-receive-nfts: false })
    )
    (ok true)
  )
)

;; ===== ADMIN FUNCTIONS =====
;; Toggle contract status
(define-public (toggle-contract-status)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set contract-active (not (var-get contract-active)))
    (ok (var-get contract-active))
  )
)

;; Update NFT status (for expired or rejected units)
(define-public (update-nft-status (token-id uint) (new-status (string-ascii 20)))
  (let (
    (metadata (unwrap! (map-get? nft-metadata token-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set nft-metadata token-id
      (merge metadata { status: new-status })
    )
    (ok true)
  )
)

;; ===== READ-ONLY FUNCTIONS =====
;; Get NFT metadata
(define-read-only (get-nft-metadata (token-id uint))
  (map-get? nft-metadata token-id)
)

;; Get NFT owner
(define-read-only (get-nft-owner (token-id uint))
  (nft-get-owner? blood-unit token-id)
)

;; Get transfer history
(define-read-only (get-transfer-history (token-id uint) (transfer-index uint))
  (map-get? transfer-history { token-id: token-id, transfer-index: transfer-index })
)

;; Get transfer count
(define-read-only (get-transfer-count (token-id uint))
  (default-to u0 (map-get? transfer-counts token-id))
)

;; Get usage record
(define-read-only (get-usage-record (token-id uint))
  (map-get? nft-usage token-id)
)

;; Get batch information
(define-read-only (get-batch-info (lot-number (string-ascii 50)))
  (map-get? batch-info lot-number)
)

;; Get recipient authorization
(define-read-only (get-recipient-auth (facility principal))
  (map-get? authorized-recipients facility)
)

;; Check if NFT is expired
(define-read-only (is-nft-expired (token-id uint))
  (match (map-get? nft-metadata token-id)
    metadata (> stacks-block-height (get expiration-date metadata))
    false
  )
)

;; Check if NFT is used
(define-read-only (is-nft-used (token-id uint))
  (is-some (map-get? nft-usage token-id))
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-minted: (var-get total-minted),
    total-transferred: (var-get total-transferred),
    current-supply: (var-get nft-counter),
    contract-active: (var-get contract-active)
  }
)

;; Get token URI (placeholder for metadata URI)
(define-read-only (get-token-uri (token-id uint))
  (ok (some (concat "https://api.bloodnft.com/metadata/" (uint-to-ascii token-id))))
)

;; Check if contract is active
(define-read-only (is-contract-active)
  (var-get contract-active)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

;; ===== HELPER FUNCTIONS =====
;; Convert uint to ascii (simplified version)
(define-private (uint-to-ascii (value uint))
  ;; This is a placeholder - in a real implementation you'd need proper uint->string conversion
  (if (is-eq value u0) "0"
  (if (is-eq value u1) "1"
  (if (is-eq value u2) "2"
  (if (is-eq value u3) "3"
  (if (is-eq value u4) "4"
  (if (is-eq value u5) "5"
  (if (is-eq value u6) "6"
  (if (is-eq value u7) "7"
  (if (is-eq value u8) "8"
  (if (is-eq value u9) "9"
  "unknown"))))))))))
)

