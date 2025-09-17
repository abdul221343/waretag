;; Title: Commodity Storage Contract
;; Version: 1.0
;; Summary: Manages warehouse storage capacity and operations for commodities
;; Description: Handles storage facility registration, capacity management, and fee calculations

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-ALREADY-EXISTS (err u402))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-INSUFFICIENT-CAPACITY (err u405))
(define-constant ERR-INVALID-WAREHOUSE (err u406))
(define-constant ERR-STORAGE-FULL (err u407))
(define-constant ERR-PAYMENT-FAILED (err u408))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-STORAGE-CAPACITY u1000)
(define-constant MAX-STORAGE-CAPACITY u10000000)
(define-constant BASE-STORAGE-FEE u100)
(define-constant QUALITY-PREMIUM-MULTIPLIER u150)

;; Data variables
(define-data-var total-warehouses uint u0)
(define-data-var total-stored-quantity uint u0)
(define-data-var contract-paused bool false)
(define-data-var base-fee-rate uint u10)

;; Map for warehouse registration and details
(define-map warehouse-registry
  { warehouse-id: (string-ascii 128) }
  {
    operator: principal,
    location: (string-ascii 256),
    total-capacity: uint,
    used-capacity: uint,
    storage-fee-rate: uint,
    is-active: bool,
    registration-date: uint,
    certification-level: uint,
    temperature-controlled: bool
  }
)

;; Map for storage allocations
(define-map storage-allocations
  { warehouse-id: (string-ascii 128), batch-id: uint }
  {
    owner: principal,
    commodity-type: (string-ascii 64),
    quantity: uint,
    storage-date: uint,
    expected-duration: uint,
    fees-paid: uint,
    quality-conditions: (string-ascii 128)
  }
)

;; Map for operator permissions
(define-map operator-permissions
  { operator: principal }
  {
    can-register-warehouse: bool,
    can-modify-capacity: bool,
    can-set-fees: bool,
    is-verified: bool
  }
)

;; Map for storage fee history
(define-map fee-payments
  { warehouse-id: (string-ascii 128), batch-id: uint, payment-id: uint }
  {
    payer: principal,
    amount: uint,
    payment-date: uint,
    period-covered: uint
  }
)

;; Map for warehouse capacity reservations
(define-map capacity-reservations
  { warehouse-id: (string-ascii 128), reservation-id: uint }
  {
    reserver: principal,
    reserved-amount: uint,
    reservation-date: uint,
    expiry-date: uint,
    is-active: bool
  }
)

;; Map to track commodity types per warehouse
(define-map warehouse-commodities
  { warehouse-id: (string-ascii 128), commodity-type: (string-ascii 64) }
  { quantity-stored: uint, last-updated: uint }
)

;; Public function to register a new warehouse
(define-public (register-warehouse
    (warehouse-id (string-ascii 128))
    (location (string-ascii 256))
    (total-capacity uint)
    (storage-fee-rate uint)
    (certification-level uint)
    (temperature-controlled bool))
  (let (
    (current-block stacks-block-height)
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? warehouse-registry { warehouse-id: warehouse-id })) ERR-ALREADY-EXISTS)
    (asserts! (>= total-capacity MIN-STORAGE-CAPACITY) ERR-INVALID-AMOUNT)
    (asserts! (<= total-capacity MAX-STORAGE-CAPACITY) ERR-INVALID-AMOUNT)
    (asserts! (is-authorized-operator tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Register warehouse
    (map-set warehouse-registry
      { warehouse-id: warehouse-id }
      {
        operator: tx-sender,
        location: location,
        total-capacity: total-capacity,
        used-capacity: u0,
        storage-fee-rate: storage-fee-rate,
        is-active: true,
        registration-date: current-block,
        certification-level: certification-level,
        temperature-controlled: temperature-controlled
      }
    )
    
    ;; Update total warehouses
    (var-set total-warehouses (+ (var-get total-warehouses) u1))
    
    (ok warehouse-id)
  )
)

;; Public function to allocate storage space
(define-public (allocate-storage
    (warehouse-id (string-ascii 128))
    (batch-id uint)
    (commodity-type (string-ascii 64))
    (quantity uint)
    (expected-duration uint)
    (quality-conditions (string-ascii 128)))
  (let (
    (warehouse-info (unwrap! (map-get? warehouse-registry { warehouse-id: warehouse-id }) ERR-NOT-FOUND))
    (available-capacity (- (get total-capacity warehouse-info) (get used-capacity warehouse-info)))
    (storage-fee (calculate-storage-fee warehouse-id quantity expected-duration))
    (current-block stacks-block-height)
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active warehouse-info) ERR-INVALID-WAREHOUSE)
    (asserts! (>= available-capacity quantity) ERR-INSUFFICIENT-CAPACITY)
    (asserts! (is-none (map-get? storage-allocations { warehouse-id: warehouse-id, batch-id: batch-id })) ERR-ALREADY-EXISTS)
    
    ;; Create storage allocation
    (map-set storage-allocations
      { warehouse-id: warehouse-id, batch-id: batch-id }
      {
        owner: tx-sender,
        commodity-type: commodity-type,
        quantity: quantity,
        storage-date: current-block,
        expected-duration: expected-duration,
        fees-paid: storage-fee,
        quality-conditions: quality-conditions
      }
    )
    
    ;; Update warehouse capacity
    (map-set warehouse-registry
      { warehouse-id: warehouse-id }
      (merge warehouse-info { used-capacity: (+ (get used-capacity warehouse-info) quantity) })
    )
    
    ;; Update commodity tracking
    (let (
      (current-commodity-quantity (default-to u0 (get quantity-stored 
        (map-get? warehouse-commodities { warehouse-id: warehouse-id, commodity-type: commodity-type }))))
    )
      (map-set warehouse-commodities
        { warehouse-id: warehouse-id, commodity-type: commodity-type }
        { quantity-stored: (+ current-commodity-quantity quantity), last-updated: current-block }
      )
    )
    
    ;; Update total stored quantity
    (var-set total-stored-quantity (+ (var-get total-stored-quantity) quantity))
    
    (ok batch-id)
  )
)

;; Public function to release storage space
(define-public (release-storage
    (warehouse-id (string-ascii 128))
    (batch-id uint)
    (quantity-to-release uint))
  (let (
    (warehouse-info (unwrap! (map-get? warehouse-registry { warehouse-id: warehouse-id }) ERR-NOT-FOUND))
    (storage-info (unwrap! (map-get? storage-allocations { warehouse-id: warehouse-id, batch-id: batch-id }) ERR-NOT-FOUND))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq tx-sender (get owner storage-info)) ERR-NOT-AUTHORIZED)
    (asserts! (>= (get quantity storage-info) quantity-to-release) ERR-INVALID-AMOUNT)
    
    ;; Update storage allocation
    (map-set storage-allocations
      { warehouse-id: warehouse-id, batch-id: batch-id }
      (merge storage-info { quantity: (- (get quantity storage-info) quantity-to-release) })
    )
    
    ;; Update warehouse capacity
    (map-set warehouse-registry
      { warehouse-id: warehouse-id }
      (merge warehouse-info { used-capacity: (- (get used-capacity warehouse-info) quantity-to-release) })
    )
    
    ;; Update commodity tracking
    (let (
      (current-commodity-quantity (default-to u0 (get quantity-stored 
        (map-get? warehouse-commodities { warehouse-id: warehouse-id, commodity-type: (get commodity-type storage-info) }))))
    )
      (map-set warehouse-commodities
        { warehouse-id: warehouse-id, commodity-type: (get commodity-type storage-info) }
        { quantity-stored: (- current-commodity-quantity quantity-to-release), last-updated: stacks-block-height }
      )
    )
    
    ;; Update total stored quantity
    (var-set total-stored-quantity (- (var-get total-stored-quantity) quantity-to-release))
    
    (ok true)
  )
)

;; Public function to update storage fees
(define-public (update-storage-fee-rate
    (warehouse-id (string-ascii 128))
    (new-fee-rate uint))
  (let (
    (warehouse-info (unwrap! (map-get? warehouse-registry { warehouse-id: warehouse-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get operator warehouse-info)) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    
    (map-set warehouse-registry
      { warehouse-id: warehouse-id }
      (merge warehouse-info { storage-fee-rate: new-fee-rate })
    )
    
    (ok true)
  )
)

;; Public function to reserve capacity
(define-public (reserve-capacity
    (warehouse-id (string-ascii 128))
    (reservation-id uint)
    (amount uint)
    (duration uint))
  (let (
    (warehouse-info (unwrap! (map-get? warehouse-registry { warehouse-id: warehouse-id }) ERR-NOT-FOUND))
    (available-capacity (- (get total-capacity warehouse-info) (get used-capacity warehouse-info)))
    (expiry-date (+ stacks-block-height duration))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (>= available-capacity amount) ERR-INSUFFICIENT-CAPACITY)
    (asserts! (is-none (map-get? capacity-reservations { warehouse-id: warehouse-id, reservation-id: reservation-id })) ERR-ALREADY-EXISTS)
    
    (map-set capacity-reservations
      { warehouse-id: warehouse-id, reservation-id: reservation-id }
      {
        reserver: tx-sender,
        reserved-amount: amount,
        reservation-date: stacks-block-height,
        expiry-date: expiry-date,
        is-active: true
      }
    )
    
    (ok true)
  )
)

;; Admin function to add authorized operators
(define-public (add-authorized-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set operator-permissions
      { operator: operator }
      {
        can-register-warehouse: true,
        can-modify-capacity: true,
        can-set-fees: true,
        is-verified: true
      }
    )
    (ok true)
  )
)

;; Admin function to pause/unpause contract
(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

;; Read-only function to get warehouse details
(define-read-only (get-warehouse-info (warehouse-id (string-ascii 128)))
  (map-get? warehouse-registry { warehouse-id: warehouse-id })
)

;; Read-only function to get storage allocation details
(define-read-only (get-storage-allocation (warehouse-id (string-ascii 128)) (batch-id uint))
  (map-get? storage-allocations { warehouse-id: warehouse-id, batch-id: batch-id })
)

;; Read-only function to calculate storage fees
(define-read-only (calculate-storage-fee (warehouse-id (string-ascii 128)) (quantity uint) (duration uint))
  (match (map-get? warehouse-registry { warehouse-id: warehouse-id })
    warehouse-info (
      let (
        (base-fee (* (get storage-fee-rate warehouse-info) quantity))
        (duration-factor (+ u100 (* duration u5)))
        (quality-factor (if (get temperature-controlled warehouse-info) QUALITY-PREMIUM-MULTIPLIER u100))
      )
        (/ (* (* base-fee duration-factor) quality-factor) u10000)
    )
    u0
  )
)

;; Read-only function to get available capacity
(define-read-only (get-available-capacity (warehouse-id (string-ascii 128)))
  (match (map-get? warehouse-registry { warehouse-id: warehouse-id })
    warehouse-info (- (get total-capacity warehouse-info) (get used-capacity warehouse-info))
    u0
  )
)

;; Read-only function to get commodity quantity in warehouse
(define-read-only (get-commodity-quantity (warehouse-id (string-ascii 128)) (commodity-type (string-ascii 64)))
  (default-to u0 (get quantity-stored 
    (map-get? warehouse-commodities { warehouse-id: warehouse-id, commodity-type: commodity-type })))
)

;; Read-only function to get contract statistics
(define-read-only (get-contract-stats)
  {
    total-warehouses: (var-get total-warehouses),
    total-stored-quantity: (var-get total-stored-quantity),
    contract-paused: (var-get contract-paused),
    base-fee-rate: (var-get base-fee-rate)
  }
)

;; Private function to check if operator is authorized
(define-private (is-authorized-operator (operator principal))
  (match (map-get? operator-permissions { operator: operator })
    permissions (
      and
        (get is-verified permissions)
        (get can-register-warehouse permissions)
    )
    false
  )
)

