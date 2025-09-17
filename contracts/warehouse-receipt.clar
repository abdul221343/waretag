;; Title: Warehouse Receipt Contract
;; Version: 1.0
;; Summary: Digital tokenized warehouse receipts for commodity storage
;; Description: Manages issuance, transfer and tracking of warehouse receipt tokens

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-ALREADY-EXISTS (err u402))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-INSUFFICIENT-BALANCE (err u403))
(define-constant ERR-EXPIRED (err u410))
(define-constant ERR-INVALID-QUALITY (err u411))
(define-constant ERR-TRANSFER-FAILED (err u412))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-QUANTITY u1)
(define-constant MAX-QUALITY-GRADE u10)

;; Data variables
(define-data-var next-receipt-id uint u1)
(define-data-var total-receipts uint u0)
(define-data-var contract-paused bool false)

;; Data maps for receipt information
(define-map receipt-details
  { receipt-id: uint }
  {
    owner: principal,
    commodity-type: (string-ascii 64),
    quantity: uint,
    quality-grade: uint,
    storage-location: (string-ascii 128),
    warehouse-operator: principal,
    issue-date: uint,
    expiry-date: uint,
    storage-fees-paid: uint,
    is-active: bool
  }
)

;; Map to track receipt balances per user
(define-map receipt-balances
  { owner: principal, receipt-id: uint }
  { balance: uint }
)

;; Map to track total supply of each receipt
(define-map receipt-supply
  { receipt-id: uint }
  { total-supply: uint }
)

;; Map for approved operators
(define-map approved-operators
  { operator: principal }
  { is-approved: bool }
)

;; Map for warehouse operator permissions
(define-map warehouse-permissions
  { operator: principal, warehouse: (string-ascii 128) }
  { can-issue: bool, can-modify: bool }
)

;; Map for commodity quality standards
(define-map quality-standards
  { commodity: (string-ascii 64), grade: uint }
  { description: (string-ascii 256), moisture-content: uint, protein-content: uint }
)

;; Public function to issue new warehouse receipt
(define-public (issue-receipt 
    (commodity-type (string-ascii 64))
    (quantity uint)
    (quality-grade uint)
    (storage-location (string-ascii 128))
    (warehouse-operator principal)
    (expiry-date uint)
    (storage-fees uint))
  (let (
    (receipt-id (var-get next-receipt-id))
    (current-block stacks-block-height)
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (>= quantity MIN-QUANTITY) ERR-INVALID-AMOUNT)
    (asserts! (<= quality-grade MAX-QUALITY-GRADE) ERR-INVALID-QUALITY)
    (asserts! (> expiry-date current-block) ERR-EXPIRED)
    (asserts! (is-authorized-operator warehouse-operator storage-location) ERR-NOT-AUTHORIZED)
    
    ;; Create receipt details
    (map-set receipt-details
      { receipt-id: receipt-id }
      {
        owner: tx-sender,
        commodity-type: commodity-type,
        quantity: quantity,
        quality-grade: quality-grade,
        storage-location: storage-location,
        warehouse-operator: warehouse-operator,
        issue-date: current-block,
        expiry-date: expiry-date,
        storage-fees-paid: storage-fees,
        is-active: true
      }
    )
    
    ;; Set initial balance
    (map-set receipt-balances
      { owner: tx-sender, receipt-id: receipt-id }
      { balance: quantity }
    )
    
    ;; Set total supply
    (map-set receipt-supply
      { receipt-id: receipt-id }
      { total-supply: quantity }
    )
    
    ;; Update counters
    (var-set next-receipt-id (+ receipt-id u1))
    (var-set total-receipts (+ (var-get total-receipts) u1))
    
    (ok receipt-id)
  )
)

;; Public function to transfer receipt tokens
(define-public (transfer-receipt
    (receipt-id uint)
    (amount uint)
    (from principal)
    (to principal))
  (let (
    (from-balance (default-to u0 (get balance (map-get? receipt-balances { owner: from, receipt-id: receipt-id }))))
    (to-balance (default-to u0 (get balance (map-get? receipt-balances { owner: to, receipt-id: receipt-id }))))
    (receipt-info (unwrap! (map-get? receipt-details { receipt-id: receipt-id }) ERR-NOT-FOUND))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq tx-sender from) (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
    (asserts! (>= from-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (get is-active receipt-info) ERR-NOT-FOUND)
    (asserts! (> (get expiry-date receipt-info) stacks-block-height) ERR-EXPIRED)
    
    ;; Update balances
    (map-set receipt-balances
      { owner: from, receipt-id: receipt-id }
      { balance: (- from-balance amount) }
    )
    
    (map-set receipt-balances
      { owner: to, receipt-id: receipt-id }
      { balance: (+ to-balance amount) }
    )
    
    ;; Update ownership if full transfer
    (if (is-eq (- from-balance amount) u0)
      (map-set receipt-details
        { receipt-id: receipt-id }
        (merge receipt-info { owner: to })
      )
      true
    )
    
    (ok true)
  )
)

;; Public function to redeem receipt (withdraw commodity)
(define-public (redeem-receipt (receipt-id uint) (amount uint))
  (let (
    (receipt-info (unwrap! (map-get? receipt-details { receipt-id: receipt-id }) ERR-NOT-FOUND))
    (user-balance (default-to u0 (get balance (map-get? receipt-balances { owner: tx-sender, receipt-id: receipt-id }))))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (get is-active receipt-info) ERR-NOT-FOUND)
    (asserts! (or (is-authorized-operator tx-sender (get storage-location receipt-info)) 
                  (is-eq tx-sender (get owner receipt-info))) ERR-NOT-AUTHORIZED)
    
    ;; Update user balance
    (map-set receipt-balances
      { owner: tx-sender, receipt-id: receipt-id }
      { balance: (- user-balance amount) }
    )
    
    ;; Update total supply
    (let (
      (current-supply (default-to u0 (get total-supply (map-get? receipt-supply { receipt-id: receipt-id }))))
    )
      (map-set receipt-supply
        { receipt-id: receipt-id }
        { total-supply: (- current-supply amount) }
      )
    )
    
    (ok true)
  )
)

;; Admin function to add approved operators
(define-public (add-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set approved-operators
      { operator: operator }
      { is-approved: true }
    )
    (ok true)
  )
)

;; Admin function to set warehouse permissions
(define-public (set-warehouse-permission
    (operator principal)
    (warehouse (string-ascii 128))
    (can-issue bool)
    (can-modify bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set warehouse-permissions
      { operator: operator, warehouse: warehouse }
      { can-issue: can-issue, can-modify: can-modify }
    )
    (ok true)
  )
)

;; Admin function to pause/unpause contract
(define-public (toggle-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

;; Read-only function to get receipt details
(define-read-only (get-receipt-details (receipt-id uint))
  (map-get? receipt-details { receipt-id: receipt-id })
)

;; Read-only function to get user balance for specific receipt
(define-read-only (get-receipt-balance (owner principal) (receipt-id uint))
  (default-to u0 (get balance (map-get? receipt-balances { owner: owner, receipt-id: receipt-id })))
)

;; Read-only function to get total supply of receipt
(define-read-only (get-receipt-supply (receipt-id uint))
  (default-to u0 (get total-supply (map-get? receipt-supply { receipt-id: receipt-id })))
)

;; Read-only function to check if receipt is valid
(define-read-only (is-receipt-valid (receipt-id uint))
  (match (map-get? receipt-details { receipt-id: receipt-id })
    receipt-info (
      and 
        (get is-active receipt-info)
        (> (get expiry-date receipt-info) stacks-block-height)
    )
    false
  )
)

;; Read-only function to get contract stats
(define-read-only (get-contract-stats)
  {
    total-receipts: (var-get total-receipts),
    next-receipt-id: (var-get next-receipt-id),
    contract-paused: (var-get contract-paused)
  }
)

;; Private function to check operator authorization
(define-private (is-authorized-operator (operator principal) (warehouse (string-ascii 128)))
  (let (
    (operator-approved (default-to false (get is-approved (map-get? approved-operators { operator: operator }))))
    (warehouse-permission (map-get? warehouse-permissions { operator: operator, warehouse: warehouse }))
  )
    (and 
      operator-approved
      (match warehouse-permission
        permissions (get can-issue permissions)
        false
      )
    )
  )
)

