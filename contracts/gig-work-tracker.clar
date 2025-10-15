;; Gig Work Tracker
;; Track freelancer work hours and earnings across platforms, calculate benefit contributions,
;; manage qualification periods, verify employment status, and maintain worker benefit accounts

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u400))
(define-constant ERR-NOT-FOUND (err u401))
(define-constant ERR-INVALID-PARAMS (err u402))
(define-constant ERR-ALREADY-EXISTS (err u403))
(define-constant ERR-INSUFFICIENT-HOURS (err u404))
(define-constant MIN-WEEKLY-HOURS u10) ;; Minimum 10 hours per week for benefits eligibility
(define-constant MIN-MONTHLY-EARNINGS u100000000) ;; $100 minimum monthly earnings in micro-STX
(define-constant BENEFIT-CONTRIBUTION-RATE u5) ;; 5% of earnings toward benefits

;; Data Variables
(define-data-var next-worker-id uint u1)
(define-data-var next-platform-id uint u1)
(define-data-var total-tracked-earnings uint u0)
(define-data-var total-tracked-hours uint u0)

;; Data Maps
(define-map registered-workers
  { worker-id: uint }
  {
    worker-address: principal,
    worker-name: (string-ascii 100),
    email: (string-ascii 100),
    registration-date: uint,
    verification-status: (string-ascii 20), ;; pending, verified, suspended
    connected-platforms: (list 10 (string-ascii 50)),
    total-lifetime-earnings: uint,
    total-lifetime-hours: uint,
    qualification-status: (string-ascii 20), ;; qualified, pending, not-qualified
    benefits-enrolled: bool,
    last-activity: uint
  }
)

(define-map platform-connections
  { worker-id: uint, platform-name: (string-ascii 50) }
  {
    platform-user-id: (string-ascii 100),
    connection-date: uint,
    verification-method: (string-ascii 50),
    api-token-hash: (buff 32), ;; Hashed for security
    last-sync: uint,
    sync-status: (string-ascii 20), ;; active, error, disconnected
    platform-earnings: uint,
    platform-hours: uint,
    is-active: bool
  }
)

(define-map work-sessions
  { session-id: uint }
  {
    worker-id: uint,
    platform-name: (string-ascii 50),
    work-type: (string-ascii 100), ;; delivery, rideshare, freelance, task
    start-time: uint,
    end-time: uint,
    hours-worked: uint,
    earnings-gross: uint,
    earnings-net: uint,
    location: (string-ascii 100),
    session-hash: (buff 32), ;; For verification
    verification-status: (string-ascii 20)
  }
)

(define-map benefit-contributions
  { worker-id: uint, period: uint }
  {
    gross-earnings: uint,
    net-earnings: uint,
    hours-worked: uint,
    contribution-amount: uint,
    contribution-rate: uint,
    payment-status: (string-ascii 20),
    due-date: uint,
    payment-date: uint,
    period-start: uint,
    period-end: uint
  }
)

(define-map qualification-tracking
  { worker-id: uint, qualification-period: uint }
  {
    period-start: uint,
    period-end: uint,
    total-hours: uint,
    total-earnings: uint,
    active-platforms: uint,
    meets-hours-requirement: bool,
    meets-earnings-requirement: bool,
    overall-qualified: bool,
    assessment-date: uint
  }
)

(define-map worker-accounts
  { worker-id: uint }
  {
    account-balance: uint,
    total-contributions: uint,
    pending-contributions: uint,
    lifetime-benefits: uint,
    account-status: (string-ascii 20), ;; active, suspended, closed
    last-contribution: uint,
    next-due-date: uint,
    auto-pay-enabled: bool
  }
)

(define-map platform-registry
  { platform-id: uint }
  {
    platform-name: (string-ascii 100),
    platform-type: (string-ascii 50), ;; gig-delivery, rideshare, freelance, marketplace
    api-endpoint: (string-ascii 200),
    verification-method: (string-ascii 100),
    supported-data: (list 5 (string-ascii 50)), ;; hours, earnings, location, etc
    integration-status: (string-ascii 20),
    total-connected-workers: uint,
    registration-date: uint
  }
)

;; Private Functions
(define-private (calculate-benefit-contribution (gross-earnings uint) (contribution-rate uint))
  (/ (* gross-earnings contribution-rate) u100)
)

(define-private (verify-work-session (worker-id uint) (platform-name (string-ascii 50)) (hours uint) (earnings uint))
  ;; Simplified verification - would integrate with platform APIs
  (and
    (> hours u0)
    (> earnings u0)
    (<= hours u24) ;; Maximum 24 hours per day
  )
)

(define-private (check-qualification-requirements (worker-id uint) (period-hours uint) (period-earnings uint))
  (let (
    (weekly-hours (/ period-hours u4)) ;; Assuming 4-week assessment period
    (meets-hours (>= weekly-hours MIN-WEEKLY-HOURS))
    (meets-earnings (>= period-earnings MIN-MONTHLY-EARNINGS))
  )
    (and meets-hours meets-earnings)
  )
)

(define-private (update-worker-totals (worker-id uint) (additional-hours uint) (additional-earnings uint))
  (let (
    (worker (unwrap! (map-get? registered-workers { worker-id: worker-id }) false))
  )
    (map-set registered-workers
      { worker-id: worker-id }
      (merge worker {
        total-lifetime-earnings: (+ (get total-lifetime-earnings worker) additional-earnings),
        total-lifetime-hours: (+ (get total-lifetime-hours worker) additional-hours),
        last-activity: burn-block-height
      })
    )
    true
  )
)

(define-private (generate-session-hash (worker-id uint) (platform (string-ascii 50)) (start-time uint) (earnings uint))
  (keccak256 (concat
    (unwrap-panic (to-consensus-buff? worker-id))
    (concat
      (unwrap-panic (to-consensus-buff? start-time))
      (unwrap-panic (to-consensus-buff? earnings))
    )
  ))
)

;; Public Functions
(define-public (register-worker (worker-name (string-ascii 100)) (email (string-ascii 100)))
  (let (
    (worker-id (var-get next-worker-id))
  )
    (asserts! (> (len worker-name) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len email) u0) ERR-INVALID-PARAMS)
    
    (map-set registered-workers
      { worker-id: worker-id }
      {
        worker-address: tx-sender,
        worker-name: worker-name,
        email: email,
        registration-date: burn-block-height,
        verification-status: "pending",
        connected-platforms: (list),
        total-lifetime-earnings: u0,
        total-lifetime-hours: u0,
        qualification-status: "pending",
        benefits-enrolled: false,
        last-activity: burn-block-height
      }
    )
    
    ;; Initialize worker account
    (map-set worker-accounts
      { worker-id: worker-id }
      {
        account-balance: u0,
        total-contributions: u0,
        pending-contributions: u0,
        lifetime-benefits: u0,
        account-status: "active",
        last-contribution: u0,
        next-due-date: (+ burn-block-height u4320), ;; 30 days from now
        auto-pay-enabled: false
      }
    )
    
    (var-set next-worker-id (+ worker-id u1))
    (ok worker-id)
  )
)

(define-public (connect-platform (worker-id uint) (platform-name (string-ascii 50)) (platform-user-id (string-ascii 100)) (api-token-hash (buff 32)))
  (let (
    (worker (unwrap! (map-get? registered-workers { worker-id: worker-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get worker-address worker)) ERR-UNAUTHORIZED)
    (asserts! (> (len platform-name) u0) ERR-INVALID-PARAMS)
    
    (map-set platform-connections
      { worker-id: worker-id, platform-name: platform-name }
      {
        platform-user-id: platform-user-id,
        connection-date: burn-block-height,
        verification-method: "api-token",
        api-token-hash: api-token-hash,
        last-sync: burn-block-height,
        sync-status: "active",
        platform-earnings: u0,
        platform-hours: u0,
        is-active: true
      }
    )
    
    ;; Update worker's connected platforms list (simplified)
    (map-set registered-workers
      { worker-id: worker-id }
      (merge worker {
        connected-platforms: (default-to (get connected-platforms worker) (as-max-len? (append (get connected-platforms worker) platform-name) u10))
      })
    )
    
    (ok true)
  )
)

(define-public (record-work-session (worker-id uint) (platform-name (string-ascii 50)) (work-type (string-ascii 100)) (hours-worked uint) (earnings-gross uint) (earnings-net uint))
  (let (
    (worker (unwrap! (map-get? registered-workers { worker-id: worker-id }) ERR-NOT-FOUND))
    (session-id (+ (* worker-id u1000000) burn-block-height)) ;; Simple session ID generation
    (session-hash (generate-session-hash worker-id platform-name burn-block-height earnings-gross))
  )
    (asserts! (is-eq tx-sender (get worker-address worker)) ERR-UNAUTHORIZED)
    (asserts! (verify-work-session worker-id platform-name hours-worked earnings-gross) ERR-INVALID-PARAMS)
    
    ;; Record work session
    (map-set work-sessions
      { session-id: session-id }
      {
        worker-id: worker-id,
        platform-name: platform-name,
        work-type: work-type,
        start-time: burn-block-height,
        end-time: (+ burn-block-height hours-worked), ;; Simplified
        hours-worked: hours-worked,
        earnings-gross: earnings-gross,
        earnings-net: earnings-net,
        location: "remote", ;; Simplified
        session-hash: session-hash,
        verification-status: "verified"
      }
    )
    
    ;; Update platform connection stats
    (map-set platform-connections
      { worker-id: worker-id, platform-name: platform-name }
      (merge (default-to 
        {
          platform-user-id: "",
          connection-date: u0,
          verification-method: "manual",
          api-token-hash: 0x00,
          last-sync: u0,
          sync-status: "active",
          platform-earnings: u0,
          platform-hours: u0,
          is-active: true
        }
        (map-get? platform-connections { worker-id: worker-id, platform-name: platform-name })
      ) {
        platform-earnings: (+ (get platform-earnings (default-to 
          {
            platform-user-id: "",
            connection-date: u0,
            verification-method: "manual",
            api-token-hash: 0x00,
            last-sync: u0,
            sync-status: "active",
            platform-earnings: u0,
            platform-hours: u0,
            is-active: true
          }
          (map-get? platform-connections { worker-id: worker-id, platform-name: platform-name })
        )) earnings-gross),
        platform-hours: (+ (get platform-hours (default-to 
          {
            platform-user-id: "",
            connection-date: u0,
            verification-method: "manual",
            api-token-hash: 0x00,
            last-sync: u0,
            sync-status: "active",
            platform-earnings: u0,
            platform-hours: u0,
            is-active: true
          }
          (map-get? platform-connections { worker-id: worker-id, platform-name: platform-name })
        )) hours-worked),
        last-sync: burn-block-height
      })
    )
    
    ;; Update worker totals
    (update-worker-totals worker-id hours-worked earnings-gross)
    
    ;; Update global tracking
    (var-set total-tracked-earnings (+ (var-get total-tracked-earnings) earnings-gross))
    (var-set total-tracked-hours (+ (var-get total-tracked-hours) hours-worked))
    
    (ok session-id)
  )
)

(define-public (calculate-contributions (worker-id uint) (period uint))
  (let (
    (worker (unwrap! (map-get? registered-workers { worker-id: worker-id }) ERR-NOT-FOUND))
    ;; Simplified: use last month's earnings from worker totals
    (period-earnings (/ (get total-lifetime-earnings worker) u12)) ;; Average monthly
    (period-hours (/ (get total-lifetime-hours worker) u12)) ;; Average monthly
    (contribution-amount (calculate-benefit-contribution period-earnings BENEFIT-CONTRIBUTION-RATE))
  )
    (asserts! (is-eq tx-sender (get worker-address worker)) ERR-UNAUTHORIZED)
    
    (map-set benefit-contributions
      { worker-id: worker-id, period: period }
      {
        gross-earnings: period-earnings,
        net-earnings: (- period-earnings contribution-amount),
        hours-worked: period-hours,
        contribution-amount: contribution-amount,
        contribution-rate: BENEFIT-CONTRIBUTION-RATE,
        payment-status: "calculated",
        due-date: (+ burn-block-height u4320), ;; 30 days to pay
        payment-date: u0,
        period-start: (- burn-block-height u4320),
        period-end: burn-block-height
      }
    )
    
    (ok contribution-amount)
  )
)

(define-public (pay-contribution (worker-id uint) (period uint) (payment-amount uint))
  (let (
    (worker (unwrap! (map-get? registered-workers { worker-id: worker-id }) ERR-NOT-FOUND))
    (contribution (unwrap! (map-get? benefit-contributions { worker-id: worker-id, period: period }) ERR-NOT-FOUND))
    (account (unwrap! (map-get? worker-accounts { worker-id: worker-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get worker-address worker)) ERR-UNAUTHORIZED)
    (asserts! (>= payment-amount (get contribution-amount contribution)) ERR-INVALID-PARAMS)
    
    ;; Process STX payment
    (try! (stx-transfer? payment-amount tx-sender (as-contract tx-sender)))
    
    ;; Update contribution record
    (map-set benefit-contributions
      { worker-id: worker-id, period: period }
      (merge contribution {
        payment-status: "paid",
        payment-date: burn-block-height
      })
    )
    
    ;; Update worker account
    (map-set worker-accounts
      { worker-id: worker-id }
      (merge account {
        account-balance: (+ (get account-balance account) payment-amount),
        total-contributions: (+ (get total-contributions account) payment-amount),
        last-contribution: burn-block-height,
        next-due-date: (+ burn-block-height u4320) ;; Next month
      })
    )
    
    (ok true)
  )
)

(define-public (assess-qualification (worker-id uint) (assessment-period uint))
  (let (
    (worker (unwrap! (map-get? registered-workers { worker-id: worker-id }) ERR-NOT-FOUND))
    ;; Simplified: use current totals for assessment
    (period-hours (get total-lifetime-hours worker))
    (period-earnings (get total-lifetime-earnings worker))
    (qualified (check-qualification-requirements worker-id period-hours period-earnings))
  )
    ;; Can be called by worker or contract owner
    (asserts! (or (is-eq tx-sender (get worker-address worker)) (is-eq tx-sender CONTRACT-OWNER)) ERR-UNAUTHORIZED)
    
    (map-set qualification-tracking
      { worker-id: worker-id, qualification-period: assessment-period }
      {
        period-start: (- burn-block-height u4320),
        period-end: burn-block-height,
        total-hours: period-hours,
        total-earnings: period-earnings,
        active-platforms: (len (get connected-platforms worker)),
        meets-hours-requirement: (>= (/ period-hours u4) MIN-WEEKLY-HOURS),
        meets-earnings-requirement: (>= period-earnings MIN-MONTHLY-EARNINGS),
        overall-qualified: qualified,
        assessment-date: burn-block-height
      }
    )
    
    ;; Update worker qualification status
    (map-set registered-workers
      { worker-id: worker-id }
      (merge worker {
        qualification-status: (if qualified "qualified" "not-qualified")
      })
    )
    
    (ok qualified)
  )
)

(define-public (verify-employment-status (worker-id uint))
  (let (
    (worker (unwrap! (map-get? registered-workers { worker-id: worker-id }) ERR-NOT-FOUND))
  )
    ;; Can be called by anyone for verification purposes
    (asserts! (is-eq (get verification-status worker) "verified") ERR-INVALID-PARAMS)
    
    (ok {
      worker-id: worker-id,
      verification-status: (get verification-status worker),
      qualification-status: (get qualification-status worker),
      total-hours: (get total-lifetime-hours worker),
      total-earnings: (get total-lifetime-earnings worker),
      benefits-enrolled: (get benefits-enrolled worker),
      last-activity: (get last-activity worker)
    })
  )
)

;; Read-only functions
(define-read-only (get-worker (worker-id uint))
  (map-get? registered-workers { worker-id: worker-id })
)

(define-read-only (get-platform-connection (worker-id uint) (platform-name (string-ascii 50)))
  (map-get? platform-connections { worker-id: worker-id, platform-name: platform-name })
)

(define-read-only (get-work-session (session-id uint))
  (map-get? work-sessions { session-id: session-id })
)

(define-read-only (get-benefit-contribution (worker-id uint) (period uint))
  (map-get? benefit-contributions { worker-id: worker-id, period: period })
)

(define-read-only (get-qualification-status (worker-id uint) (period uint))
  (map-get? qualification-tracking { worker-id: worker-id, qualification-period: period })
)

(define-read-only (get-worker-account (worker-id uint))
  (map-get? worker-accounts { worker-id: worker-id })
)

(define-read-only (get-platform-registry (platform-id uint))
  (map-get? platform-registry { platform-id: platform-id })
)

(define-read-only (get-platform-statistics)
  {
    total-workers: (var-get next-worker-id),
    total-tracked-earnings: (var-get total-tracked-earnings),
    total-tracked-hours: (var-get total-tracked-hours),
    contribution-rate: BENEFIT-CONTRIBUTION-RATE
  }
)

(define-read-only (calculate-required-contribution (earnings uint))
  (calculate-benefit-contribution earnings BENEFIT-CONTRIBUTION-RATE)
)
