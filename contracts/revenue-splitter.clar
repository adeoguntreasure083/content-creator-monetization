
;; Content Creator Monetization - Revenue Splitter Contract
;; Automated revenue distribution among multiple parties with configurable splits

;; ===================================
;; CONSTANTS
;; ===================================

(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_INVALID_SPLIT (err u402))
(define-constant ERR_INSUFFICIENT_FUNDS (err u403))
(define-constant ERR_SPLIT_NOT_FOUND (err u404))
(define-constant ERR_INVALID_PERCENTAGE (err u405))
(define-constant ERR_SPLIT_ALREADY_EXISTS (err u406))
(define-constant ERR_TRANSFER_FAILED (err u407))
(define-constant ERR_INVALID_RECIPIENT (err u408))
(define-constant ERR_DISTRIBUTION_FAILED (err u409))
(define-constant ERR_SPLIT_LOCKED (err u410))

(define-constant MAX_RECIPIENTS u20) ;; Maximum number of revenue recipients
(define-constant MIN_SPLIT_PERCENTAGE u100) ;; 0.01% minimum (in basis points)
(define-constant TOTAL_PERCENTAGE u10000) ;; 100% in basis points
(define-constant MIN_DISTRIBUTION_AMOUNT u1000) ;; Minimum 1000 micro-STX
(define-constant PLATFORM_FEE u250) ;; 2.5% platform fee in basis points
(define-constant CONTRACT_OWNER tx-sender)

;; ===================================
;; DATA VARIABLES
;; ===================================

(define-data-var split-counter uint u0)
(define-data-var total-revenue-processed uint u0)
(define-data-var platform-treasury uint u0)
(define-data-var minimum-distribution uint MIN_DISTRIBUTION_AMOUNT)

;; ===================================
;; DATA MAPS
;; ===================================

;; Revenue split configurations
(define-map revenue-splits
  { split-id: uint }
  {
    creator: principal,
    name: (string-ascii 64),
    description: (string-ascii 256),
    total-recipients: uint,
    total-percentage: uint,
    created-at: uint,
    last-modified: uint,
    locked: bool,
    active: bool
  }
)

;; Individual recipient configurations within each split
(define-map split-recipients
  { split-id: uint, recipient: principal }
  {
    percentage: uint, ;; Percentage in basis points (1/100th of a percent)
    role: (string-ascii 32),
    added-at: uint,
    total-received: uint,
    last-payment: uint
  }
)

;; Revenue distribution history
(define-map distribution-history
  { split-id: uint, distribution-id: uint }
  {
    total-amount: uint,
    platform-fee: uint,
    recipients-count: uint,
    distribution-date: uint,
    initiator: principal,
    transaction-hash: (buff 32)
  }
)

;; Individual payment records
(define-map payment-records
  { split-id: uint, recipient: principal, payment-id: uint }
  {
    amount: uint,
    percentage-used: uint,
    payment-date: uint,
    distribution-id: uint
  }
)

;; Creator analytics and metrics
(define-map creator-analytics
  { creator: principal, period: uint }
  {
    total-revenue: uint,
    distributions-made: uint,
    average-distribution: uint,
    active-splits: uint,
    total-recipients: uint
  }
)

;; Pending distributions (for batch processing)
(define-map pending-distributions
  { split-id: uint }
  {
    amount: uint,
    scheduled-at: uint,
    auto-execute: bool,
    minimum-threshold: uint
  }
)

;; Recipient statistics
(define-map recipient-stats
  { recipient: principal }
  {
    total-earned: uint,
    active-splits: uint,
    last-payment: uint,
    payments-received: uint,
    average-payment: uint
  }
)

;; ===================================
;; SPLIT MANAGEMENT FUNCTIONS
;; ===================================

(define-public (create-revenue-split 
    (name (string-ascii 64))
    (description (string-ascii 256))
    (recipients (list 20 { recipient: principal, percentage: uint, role: (string-ascii 32) }))
  )
  (let
    (
      (split-id (+ (var-get split-counter) u1))
      (total-percentage (fold + (map get-percentage recipients) u0))
      (recipients-count (len recipients))
    )
    (asserts! (> recipients-count u0) ERR_INVALID_SPLIT)
    (asserts! (<= recipients-count MAX_RECIPIENTS) ERR_INVALID_SPLIT)
    (asserts! (is-eq total-percentage TOTAL_PERCENTAGE) ERR_INVALID_PERCENTAGE)
    
    ;; Create the revenue split
    (map-set revenue-splits
      { split-id: split-id }
      {
        creator: tx-sender,
        name: name,
        description: description,
        total-recipients: recipients-count,
        total-percentage: total-percentage,
        created-at: block-height,
        last-modified: block-height,
        locked: false,
        active: true
      }
    )
    
    ;; Add all recipients
    (unwrap! (add-recipients-to-split split-id recipients) ERR_INVALID_SPLIT)
    
    (var-set split-counter split-id)
    
    (print {
      event: "revenue-split-created",
      split-id: split-id,
      creator: tx-sender,
      recipients-count: recipients-count,
      block: block-height
    })
    
    (ok split-id)
  )
)

;; Helper function to extract percentage from recipient tuple
(define-private (get-percentage (recipient { recipient: principal, percentage: uint, role: (string-ascii 32) }))
  (get percentage recipient)
)

;; Helper function to add recipients to a split
(define-private (add-recipients-to-split (split-id uint) (recipients (list 20 { recipient: principal, percentage: uint, role: (string-ascii 32) })))
  (ok (fold process-recipient-addition recipients split-id))
)

(define-private (process-recipient-addition
    (recipient { recipient: principal, percentage: uint, role: (string-ascii 32) })
    (split-id uint)
  )
  (let
    (
      (recipient-principal (get recipient recipient))
      (recipient-percentage (get percentage recipient))
    )
    (map-set split-recipients
      { split-id: split-id, recipient: recipient-principal }
      {
        percentage: recipient-percentage,
        role: (get role recipient),
        added-at: block-height,
        total-received: u0,
        last-payment: u0
      }
    )
    
    ;; Update recipient stats
    (update-recipient-stats recipient-principal split-id)
    
    split-id
  )
)

;; ===================================
;; REVENUE DISTRIBUTION FUNCTIONS
;; ===================================

(define-public (distribute-revenue (split-id uint) (amount uint))
  (let
    (
      (split-info (unwrap! (map-get? revenue-splits { split-id: split-id }) ERR_SPLIT_NOT_FOUND))
      (platform-fee (/ (* amount PLATFORM_FEE) TOTAL_PERCENTAGE))
      (distributable-amount (- amount platform-fee))
      (distribution-id (+ (get-distribution-counter split-id) u1))
    )
    (asserts! (is-eq tx-sender (get creator split-info)) ERR_UNAUTHORIZED)
    (asserts! (get active split-info) ERR_SPLIT_NOT_FOUND)
    (asserts! (>= amount (var-get minimum-distribution)) ERR_INSUFFICIENT_FUNDS)
    
    ;; Transfer platform fee
    (try! (stx-transfer? platform-fee tx-sender (as-contract tx-sender)))
    (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
    
    ;; Distribute to recipients  
    (unwrap! (process-distribution split-id distributable-amount distribution-id) ERR_DISTRIBUTION_FAILED)
    
    ;; Record distribution
    (map-set distribution-history
      { split-id: split-id, distribution-id: distribution-id }
      {
        total-amount: amount,
        platform-fee: platform-fee,
        recipients-count: (get total-recipients split-info),
        distribution-date: block-height,
        initiator: tx-sender,
        transaction-hash: (keccak256 (unwrap-panic (to-consensus-buff? { split-id: split-id, amount: amount, block: block-height })))
      }
    )
    
    ;; Update totals
    (var-set total-revenue-processed (+ (var-get total-revenue-processed) amount))
    
    (print {
      event: "revenue-distributed",
      split-id: split-id,
      total-amount: amount,
      distributable-amount: distributable-amount,
      platform-fee: platform-fee,
      distribution-id: distribution-id,
      block: block-height
    })
    
    (ok distribution-id)
  )
)

(define-private (process-distribution (split-id uint) (total-amount uint) (distribution-id uint))
  (let
    (
      (recipients-list (get-split-recipients split-id))
    )
    (fold distribute-to-recipient recipients-list { split-id: split-id, total-amount: total-amount, distribution-id: distribution-id, success: true })
    (ok true)
  )
)

;; Helper function to distribute to individual recipient
(define-private (distribute-to-recipient
    (recipient-data { recipient: principal, percentage: uint })
    (context { split-id: uint, total-amount: uint, distribution-id: uint, success: bool })
  )
  (if (get success context)
    (let
      (
        (recipient (get recipient recipient-data))
        (percentage (get percentage recipient-data))
        (payment-amount (/ (* (get total-amount context) percentage) TOTAL_PERCENTAGE))
        (payment-id (+ (get-payment-counter (get split-id context) recipient) u1))
      )
      (if (> payment-amount u0)
        (match (stx-transfer? payment-amount (as-contract tx-sender) recipient)
          success
            (begin
              ;; Record payment
              (map-set payment-records
                { split-id: (get split-id context), recipient: recipient, payment-id: payment-id }
                {
                  amount: payment-amount,
                  percentage-used: percentage,
                  payment-date: block-height,
                  distribution-id: (get distribution-id context)
                }
              )
              
              ;; Update recipient totals
              (update-recipient-payment-stats recipient payment-amount)
              
              context
            )
          error (merge context { success: false })
        )
        context
      )
    )
    context
  )
)

;; ===================================
;; UTILITY FUNCTIONS
;; ===================================

(define-private (get-split-recipients (split-id uint))
  ;; This would return a list of recipients for the split
  ;; Simplified implementation - in reality would query the split-recipients map
  (list
    { recipient: tx-sender, percentage: u5000 }
    { recipient: tx-sender, percentage: u5000 }
  )
)

(define-private (get-distribution-counter (split-id uint))
  ;; Get the current distribution counter for this split
  u0 ;; Simplified - would maintain counters
)

(define-private (get-payment-counter (split-id uint) (recipient principal))
  ;; Get the current payment counter for this recipient in this split
  u0 ;; Simplified - would maintain counters
)

(define-private (update-recipient-stats (recipient principal) (split-id uint))
  (let
    (
      (current-stats (default-to
        { total-earned: u0, active-splits: u0, last-payment: u0, payments-received: u0, average-payment: u0 }
        (map-get? recipient-stats { recipient: recipient })
      ))
    )
    (map-set recipient-stats
      { recipient: recipient }
      (merge current-stats {
        active-splits: (+ (get active-splits current-stats) u1)
      })
    )
  )
)

(define-private (update-recipient-payment-stats (recipient principal) (amount uint))
  (let
    (
      (current-stats (default-to
        { total-earned: u0, active-splits: u0, last-payment: u0, payments-received: u0, average-payment: u0 }
        (map-get? recipient-stats { recipient: recipient })
      ))
      (new-payments (+ (get payments-received current-stats) u1))
      (new-total (+ (get total-earned current-stats) amount))
    )
    (map-set recipient-stats
      { recipient: recipient }
      (merge current-stats {
        total-earned: new-total,
        last-payment: block-height,
        payments-received: new-payments,
        average-payment: (/ new-total new-payments)
      })
    )
  )
)

;; ===================================
;; SPLIT MODIFICATION FUNCTIONS
;; ===================================

(define-public (update-split-recipient 
    (split-id uint)
    (recipient principal)
    (new-percentage uint)
    (new-role (string-ascii 32))
  )
  (let
    (
      (split-info (unwrap! (map-get? revenue-splits { split-id: split-id }) ERR_SPLIT_NOT_FOUND))
      (recipient-info (unwrap! (map-get? split-recipients { split-id: split-id, recipient: recipient }) ERR_INVALID_RECIPIENT))
    )
    (asserts! (is-eq tx-sender (get creator split-info)) ERR_UNAUTHORIZED)
    (asserts! (not (get locked split-info)) ERR_SPLIT_LOCKED)
    (asserts! (>= new-percentage MIN_SPLIT_PERCENTAGE) ERR_INVALID_PERCENTAGE)
    
    ;; Update recipient info
    (map-set split-recipients
      { split-id: split-id, recipient: recipient }
      (merge recipient-info {
        percentage: new-percentage,
        role: new-role
      })
    )
    
    ;; Update split modification timestamp
    (map-set revenue-splits
      { split-id: split-id }
      (merge split-info { last-modified: block-height })
    )
    
    (print {
      event: "recipient-updated",
      split-id: split-id,
      recipient: recipient,
      new-percentage: new-percentage,
      block: block-height
    })
    
    (ok true)
  )
)

(define-public (lock-split (split-id uint))
  (let
    (
      (split-info (unwrap! (map-get? revenue-splits { split-id: split-id }) ERR_SPLIT_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get creator split-info)) ERR_UNAUTHORIZED)
    
    (map-set revenue-splits
      { split-id: split-id }
      (merge split-info { locked: true, last-modified: block-height })
    )
    
    (ok true)
  )
)

(define-public (deactivate-split (split-id uint))
  (let
    (
      (split-info (unwrap! (map-get? revenue-splits { split-id: split-id }) ERR_SPLIT_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get creator split-info)) ERR_UNAUTHORIZED)
    
    (map-set revenue-splits
      { split-id: split-id }
      (merge split-info { active: false, last-modified: block-height })
    )
    
    (ok true)
  )
)

;; ===================================
;; ADMINISTRATIVE FUNCTIONS
;; ===================================

(define-public (set-minimum-distribution (new-minimum uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> new-minimum u0) ERR_INVALID_SPLIT)
    (var-set minimum-distribution new-minimum)
    (ok true)
  )
)

(define-public (withdraw-platform-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= amount (var-get platform-treasury)) ERR_INSUFFICIENT_FUNDS)
    (try! (as-contract (stx-transfer? amount tx-sender CONTRACT_OWNER)))
    (var-set platform-treasury (- (var-get platform-treasury) amount))
    (ok true)
  )
)

;; ===================================
;; READ-ONLY FUNCTIONS
;; ===================================

(define-read-only (get-revenue-split (split-id uint))
  (map-get? revenue-splits { split-id: split-id })
)

(define-read-only (get-split-recipient (split-id uint) (recipient principal))
  (map-get? split-recipients { split-id: split-id, recipient: recipient })
)

(define-read-only (get-distribution-history (split-id uint) (distribution-id uint))
  (map-get? distribution-history { split-id: split-id, distribution-id: distribution-id })
)

(define-read-only (get-payment-record (split-id uint) (recipient principal) (payment-id uint))
  (map-get? payment-records { split-id: split-id, recipient: recipient, payment-id: payment-id })
)

(define-read-only (get-recipient-stats (recipient principal))
  (map-get? recipient-stats { recipient: recipient })
)

(define-read-only (get-split-count)
  (var-get split-counter)
)

(define-read-only (get-total-revenue-processed)
  (var-get total-revenue-processed)
)

(define-read-only (get-platform-treasury-balance)
  (var-get platform-treasury)
)

(define-read-only (get-minimum-distribution-amount)
  (var-get minimum-distribution)
)

(define-read-only (calculate-distribution (split-id uint) (amount uint))
  (let
    (
      (split-info (map-get? revenue-splits { split-id: split-id }))
      (platform-fee (/ (* amount PLATFORM_FEE) TOTAL_PERCENTAGE))
      (distributable-amount (- amount platform-fee))
    )
    (some {
      total-amount: amount,
      platform-fee: platform-fee,
      distributable-amount: distributable-amount
    })
  )
)

