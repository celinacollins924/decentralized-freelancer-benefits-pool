;; Benefits Pool Manager
;; Manage collective health insurance and benefits for freelancers, negotiate group rates with providers,
;; handle premium collections, coordinate benefit distributions, and ensure coverage continuity

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u500))
(define-constant ERR-NOT-FOUND (err u501))
(define-constant ERR-INVALID-PARAMS (err u502))
(define-constant ERR-INSUFFICIENT-FUNDS (err u503))
(define-constant ERR-ALREADY-EXISTS (err u504))
(define-constant ERR-NOT-ELIGIBLE (err u505))
(define-constant MIN-POOL-SIZE u100) ;; Minimum members for group rates
(define-constant ADMIN-FEE-PERCENTAGE u5) ;; 5% administrative fee

;; Data Variables
(define-data-var next-pool-id uint u1)
(define-data-var next-member-id uint u1)
(define-data-var total-premium-collected uint u0)
(define-data-var total-claims-paid uint u0)

;; Data Maps
(define-map benefit-pools
  { pool-id: uint }
  {
    pool-name: (string-ascii 200),
    benefit-type: (string-ascii 50), ;; health, dental, vision, disability, retirement
    provider-name: (string-ascii 100),
    pool-administrator: principal,
    monthly-premium: uint, ;; in micro-STX
    member-count: uint,
    total-coverage: uint, ;; total coverage amount
    group-discount: uint, ;; percentage discount from individual rates
    enrollment-open: bool,
    pool-status: (string-ascii 20), ;; active, suspended, closed
    creation-date: uint,
    min-coverage: uint,
    max-coverage: uint
  }
)

(define-map pool-members
  { member-id: uint }
  {
    member-address: principal,
    pool-id: uint,
    coverage-amount: uint,
    monthly-premium: uint,
    enrollment-date: uint,
    last-payment-date: uint,
    payment-status: (string-ascii 20), ;; current, overdue, suspended
    beneficiary: principal,
    member-type: (string-ascii 30), ;; individual, family, family-plus
    total-contributions: uint
  }
)

(define-map premium-payments
  { member-id: uint, payment-period: uint }
  {
    amount-paid: uint,
    payment-date: uint,
    payment-method: (string-ascii 20),
    late-fee: uint,
    payment-status: (string-ascii 20), ;; paid, pending, failed
    grace-period-end: uint
  }
)

(define-map benefit-claims
  { claim-id: uint }
  {
    member-id: uint,
    pool-id: uint,
    claim-amount: uint,
    claim-type: (string-ascii 50),
    claim-description: (string-ascii 500),
    filing-date: uint,
    approval-date: uint,
    payment-date: uint,
    claim-status: (string-ascii 20), ;; filed, approved, denied, paid
    approver: principal,
    payment-reference: (string-ascii 100)
  }
)

(define-map provider-contracts
  { provider-id: (string-ascii 100) }
  {
    provider-name: (string-ascii 200),
    contract-terms: (string-ascii 500),
    group-rate: uint, ;; rate per member per month
    individual-rate: uint, ;; baseline individual rate
    discount-percentage: uint,
    minimum-members: uint,
    coverage-details: (string-ascii 1000),
    contract-start: uint,
    contract-end: uint,
    is-active: bool
  }
)

(define-map group-negotiations
  { negotiation-id: uint }
  {
    pool-id: uint,
    provider-id: (string-ascii 100),
    requested-rate: uint,
    proposed-rate: uint,
    member-count: uint,
    negotiation-status: (string-ascii 20), ;; pending, approved, rejected
    negotiator: principal,
    negotiation-date: uint,
    effective-date: uint
  }
)

(define-map member-balances
  { member-id: uint }
  {
    current-balance: uint,
    premium-escrow: uint,
    pending-claims: uint,
    lifetime-contributions: uint,
    lifetime-benefits: uint,
    last-updated: uint
  }
)

;; Private Functions
(define-private (calculate-group-discount (member-count uint) (base-rate uint))
  (let (
    (discount-tier (if (>= member-count u1000) u20
                   (if (>= member-count u500) u15
                   (if (>= member-count u250) u10
                   (if (>= member-count MIN-POOL-SIZE) u5 u0)))))
  )
    (- base-rate (/ (* base-rate discount-tier) u100))
  )
)

(define-private (calculate-admin-fee (premium-amount uint))
  (/ (* premium-amount ADMIN-FEE-PERCENTAGE) u100)
)

(define-private (verify-member-eligibility (member-address principal) (pool-id uint))
  ;; Simplified eligibility check - would integrate with gig-work-tracker
  (let (
    (pool (unwrap! (map-get? benefit-pools { pool-id: pool-id }) false))
  )
    (and
      (get enrollment-open pool)
      (is-eq (get pool-status pool) "active")
    )
  )
)

(define-private (process-premium-collection (member-id uint) (amount uint))
  (let (
    (member (unwrap! (map-get? pool-members { member-id: member-id }) false))
    (admin-fee (calculate-admin-fee amount))
    (net-premium (- amount admin-fee))
  )
    ;; Update member balance
    (map-set member-balances
      { member-id: member-id }
      {
        current-balance: (+ (default-to u0 (get current-balance (map-get? member-balances { member-id: member-id }))) net-premium),
        premium-escrow: (+ (default-to u0 (get premium-escrow (map-get? member-balances { member-id: member-id }))) net-premium),
        pending-claims: (default-to u0 (get pending-claims (map-get? member-balances { member-id: member-id }))),
        lifetime-contributions: (+ (default-to u0 (get lifetime-contributions (map-get? member-balances { member-id: member-id }))) amount),
        lifetime-benefits: (default-to u0 (get lifetime-benefits (map-get? member-balances { member-id: member-id }))),
        last-updated: burn-block-height
      }
    )
    true
  )
)

;; Public Functions
(define-public (create-benefit-pool (pool-name (string-ascii 200)) (benefit-type (string-ascii 50)) (provider-name (string-ascii 100)) (base-premium uint) (coverage-amount uint))
  (let (
    (pool-id (var-get next-pool-id))
  )
    (asserts! (> (len pool-name) u0) ERR-INVALID-PARAMS)
    (asserts! (> base-premium u0) ERR-INVALID-PARAMS)
    (asserts! (> coverage-amount u0) ERR-INVALID-PARAMS)
    
    (map-set benefit-pools
      { pool-id: pool-id }
      {
        pool-name: pool-name,
        benefit-type: benefit-type,
        provider-name: provider-name,
        pool-administrator: tx-sender,
        monthly-premium: base-premium,
        member-count: u0,
        total-coverage: coverage-amount,
        group-discount: u0,
        enrollment-open: true,
        pool-status: "active",
        creation-date: burn-block-height,
        min-coverage: (/ coverage-amount u10), ;; 10% of max coverage as minimum
        max-coverage: coverage-amount
      }
    )
    
    (var-set next-pool-id (+ pool-id u1))
    (ok pool-id)
  )
)

(define-public (enroll-member (pool-id uint) (coverage-amount uint) (beneficiary principal) (member-type (string-ascii 30)))
  (let (
    (pool (unwrap! (map-get? benefit-pools { pool-id: pool-id }) ERR-NOT-FOUND))
    (member-id (var-get next-member-id))
    (discounted-premium (calculate-group-discount (get member-count pool) (get monthly-premium pool)))
  )
    (asserts! (verify-member-eligibility tx-sender pool-id) ERR-NOT-ELIGIBLE)
    (asserts! (and (>= coverage-amount (get min-coverage pool)) (<= coverage-amount (get max-coverage pool))) ERR-INVALID-PARAMS)
    
    ;; Create member record
    (map-set pool-members
      { member-id: member-id }
      {
        member-address: tx-sender,
        pool-id: pool-id,
        coverage-amount: coverage-amount,
        monthly-premium: discounted-premium,
        enrollment-date: burn-block-height,
        last-payment-date: u0,
        payment-status: "current",
        beneficiary: beneficiary,
        member-type: member-type,
        total-contributions: u0
      }
    )
    
    ;; Initialize member balance
    (map-set member-balances
      { member-id: member-id }
      {
        current-balance: u0,
        premium-escrow: u0,
        pending-claims: u0,
        lifetime-contributions: u0,
        lifetime-benefits: u0,
        last-updated: burn-block-height
      }
    )
    
    ;; Update pool member count
    (map-set benefit-pools
      { pool-id: pool-id }
      (merge pool { member-count: (+ (get member-count pool) u1) })
    )
    
    (var-set next-member-id (+ member-id u1))
    (ok member-id)
  )
)

(define-public (collect-premium (member-id uint) (payment-period uint) (payment-amount uint))
  (let (
    (member (unwrap! (map-get? pool-members { member-id: member-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get member-address member)) ERR-UNAUTHORIZED)
    (asserts! (>= payment-amount (get monthly-premium member)) ERR-INSUFFICIENT-FUNDS)
    
    ;; Process payment
    (try! (stx-transfer? payment-amount tx-sender (as-contract tx-sender)))
    
    ;; Record payment
    (map-set premium-payments
      { member-id: member-id, payment-period: payment-period }
      {
        amount-paid: payment-amount,
        payment-date: burn-block-height,
        payment-method: "stx-transfer",
        late-fee: u0,
        payment-status: "paid",
        grace-period-end: (+ burn-block-height u4320) ;; 30 days grace period
      }
    )
    
    ;; Update member payment status
    (map-set pool-members
      { member-id: member-id }
      (merge member {
        last-payment-date: burn-block-height,
        payment-status: "current",
        total-contributions: (+ (get total-contributions member) payment-amount)
      })
    )
    
    ;; Process premium collection internally
    (process-premium-collection member-id payment-amount)
    
    (var-set total-premium-collected (+ (var-get total-premium-collected) payment-amount))
    (ok true)
  )
)

(define-public (file-claim (member-id uint) (claim-amount uint) (claim-type (string-ascii 50)) (description (string-ascii 500)))
  (let (
    (member (unwrap! (map-get? pool-members { member-id: member-id }) ERR-NOT-FOUND))
    (claim-id (+ (* member-id u1000000) burn-block-height)) ;; Simple claim ID generation
  )
    (asserts! (is-eq tx-sender (get member-address member)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get payment-status member) "current") ERR-NOT-ELIGIBLE)
    (asserts! (<= claim-amount (get coverage-amount member)) ERR-INVALID-PARAMS)
    
    (map-set benefit-claims
      { claim-id: claim-id }
      {
        member-id: member-id,
        pool-id: (get pool-id member),
        claim-amount: claim-amount,
        claim-type: claim-type,
        claim-description: description,
        filing-date: burn-block-height,
        approval-date: u0,
        payment-date: u0,
        claim-status: "filed",
        approver: (get member-address member), ;; Placeholder
        payment-reference: ""
      }
    )
    
    (ok claim-id)
  )
)

(define-public (approve-claim (claim-id uint))
  (let (
    (claim (unwrap! (map-get? benefit-claims { claim-id: claim-id }) ERR-NOT-FOUND))
    (member (unwrap! (map-get? pool-members { member-id: (get member-id claim) }) ERR-NOT-FOUND))
    (pool (unwrap! (map-get? benefit-pools { pool-id: (get pool-id claim) }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get pool-administrator pool)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get claim-status claim) "filed") ERR-INVALID-PARAMS)
    
    ;; Approve and pay claim
    (try! (as-contract (stx-transfer? (get claim-amount claim) tx-sender (get member-address member))))
    
    ;; Update claim status
    (map-set benefit-claims
      { claim-id: claim-id }
      (merge claim {
        approval-date: burn-block-height,
        payment-date: burn-block-height,
        claim-status: "paid",
        approver: tx-sender,
        payment-reference: "stx-direct-transfer"
      })
    )
    
    ;; Update member balance
    (map-set member-balances
      { member-id: (get member-id claim) }
      (merge (default-to 
        { current-balance: u0, premium-escrow: u0, pending-claims: u0, lifetime-contributions: u0, lifetime-benefits: u0, last-updated: u0 }
        (map-get? member-balances { member-id: (get member-id claim) })
      ) {
        lifetime-benefits: (+ (get lifetime-benefits (default-to 
          { current-balance: u0, premium-escrow: u0, pending-claims: u0, lifetime-contributions: u0, lifetime-benefits: u0, last-updated: u0 }
          (map-get? member-balances { member-id: (get member-id claim) })
        )) (get claim-amount claim)),
        last-updated: burn-block-height
      })
    )
    
    (var-set total-claims-paid (+ (var-get total-claims-paid) (get claim-amount claim)))
    (ok true)
  )
)

(define-public (negotiate-group-rates (pool-id uint) (provider-id (string-ascii 100)) (requested-rate uint))
  (let (
    (pool (unwrap! (map-get? benefit-pools { pool-id: pool-id }) ERR-NOT-FOUND))
    (negotiation-id (+ pool-id burn-block-height)) ;; Simple negotiation ID
  )
    (asserts! (is-eq tx-sender (get pool-administrator pool)) ERR-UNAUTHORIZED)
    (asserts! (>= (get member-count pool) MIN-POOL-SIZE) ERR-INVALID-PARAMS)
    
    (map-set group-negotiations
      { negotiation-id: negotiation-id }
      {
        pool-id: pool-id,
        provider-id: provider-id,
        requested-rate: requested-rate,
        proposed-rate: u0, ;; To be filled by provider
        member-count: (get member-count pool),
        negotiation-status: "pending",
        negotiator: tx-sender,
        negotiation-date: burn-block-height,
        effective-date: u0
      }
    )
    
    (ok negotiation-id)
  )
)

;; Read-only functions
(define-read-only (get-benefit-pool (pool-id uint))
  (map-get? benefit-pools { pool-id: pool-id })
)

(define-read-only (get-pool-member (member-id uint))
  (map-get? pool-members { member-id: member-id })
)

(define-read-only (get-member-balance (member-id uint))
  (map-get? member-balances { member-id: member-id })
)

(define-read-only (get-benefit-claim (claim-id uint))
  (map-get? benefit-claims { claim-id: claim-id })
)

(define-read-only (get-premium-payment (member-id uint) (payment-period uint))
  (map-get? premium-payments { member-id: member-id, payment-period: payment-period })
)

(define-read-only (get-provider-contract (provider-id (string-ascii 100)))
  (map-get? provider-contracts { provider-id: provider-id })
)

(define-read-only (get-pool-statistics)
  {
    total-pools: (var-get next-pool-id),
    total-members: (var-get next-member-id),
    total-premiums-collected: (var-get total-premium-collected),
    total-claims-paid: (var-get total-claims-paid)
  }
)

(define-read-only (calculate-member-discount (pool-id uint))
  (match (map-get? benefit-pools { pool-id: pool-id })
    pool (calculate-group-discount (get member-count pool) (get monthly-premium pool))
    u0
  )
)
