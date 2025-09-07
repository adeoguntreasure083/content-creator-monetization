
;; Content Creator Monetization - Creator Token Contract
;; SIP-010 compliant fungible token for individual content creators

;; ===================================
;; CONSTANTS
;; ===================================

(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_INSUFFICIENT_BALANCE (err u402))
(define-constant ERR_INVALID_AMOUNT (err u403))
(define-constant ERR_TOKEN_NOT_FOUND (err u404))
(define-constant ERR_ALREADY_EXISTS (err u405))
(define-constant ERR_TRANSFER_FAILED (err u406))
(define-constant ERR_INVALID_RECIPIENT (err u407))
(define-constant ERR_STAKING_ACTIVE (err u408))
(define-constant ERR_INSUFFICIENT_STAKE (err u409))
(define-constant ERR_COOLDOWN_ACTIVE (err u410))

(define-constant TOKEN_DECIMALS u6)
(define-constant INITIAL_SUPPLY u1000000000000) ;; 1M tokens with 6 decimals
(define-constant MIN_PURCHASE_AMOUNT u1000000) ;; 1 token minimum
(define-constant STAKING_REWARD_RATE u5) ;; 5% annual staking reward
(define-constant COOLDOWN_BLOCKS u144) ;; ~24 hours
(define-constant CONTRACT_OWNER tx-sender)

;; ===================================
;; DATA VARIABLES
;; ===================================

(define-data-var token-name (string-ascii 32) "Creator Token")
(define-data-var token-symbol (string-ascii 10) "CRTR")
(define-data-var token-uri (optional (string-utf8 256)) none)
(define-data-var total-supply uint INITIAL_SUPPLY)
(define-data-var tokens-sold uint u0)
(define-data-var token-price uint u100) ;; Price in STX micro-units
(define-data-var creator-address principal CONTRACT_OWNER)
(define-data-var sales-enabled bool true)
(define-data-var staking-enabled bool true)

;; ===================================
;; DATA MAPS
;; ===================================

;; Token balances
(define-map balances
  { account: principal }
  { balance: uint }
)

;; Token allowances for transfers
(define-map allowances
  { owner: principal, spender: principal }
  { allowance: uint }
)

;; Staking information
(define-map staking-info
  { staker: principal }
  {
    staked-amount: uint,
    stake-start-block: uint,
    last-reward-block: uint,
    accumulated-rewards: uint
  }
)

;; Creator benefits and access levels
(define-map creator-benefits
  { holder: principal }
  {
    access-level: uint, ;; 1-5 tier system
    benefits-claimed: uint,
    last-interaction: uint,
    lifetime-purchases: uint
  }
)

;; Token holder governance weights
(define-map governance-weights
  { voter: principal }
  {
    voting-power: uint,
    delegated-to: (optional principal),
    proposals-voted: uint,
    last-vote-block: uint
  }
)

;; Purchase history for analytics
(define-map purchase-history
  { buyer: principal, tx-id: uint }
  {
    amount: uint,
    price-paid: uint,
    purchase-block: uint,
    purchase-method: (string-ascii 16)
  }
)

;; Creator metrics and statistics
(define-map creator-metrics
  { date: uint }
  {
    tokens-sold-daily: uint,
    revenue-generated: uint,
    new-holders: uint,
    active-stakers: uint,
    average-holding: uint
  }
)

;; ===================================
;; SIP-010 TRAIT IMPLEMENTATION
;; ===================================

(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (let
    (
      (sender-balance (get-balance sender))
      (recipient-balance (get-balance recipient))
    )
    (asserts! (is-eq tx-sender sender) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= amount sender-balance) ERR_INSUFFICIENT_BALANCE)
    (asserts! (not (is-eq sender recipient)) ERR_INVALID_RECIPIENT)
    
    ;; Update balances
    (map-set balances { account: sender } { balance: (- sender-balance amount) })
    (map-set balances { account: recipient } { balance: (+ recipient-balance amount) })
    
    ;; Update creator benefits for recipient
    (update-creator-benefits recipient amount)
    
    ;; Print transfer event
    (print {
      event: "transfer",
      sender: sender,
      recipient: recipient,
      amount: amount,
      memo: memo
    })
    
    (ok true)
  )
)

(define-public (get-name)
  (ok (var-get token-name))
)

(define-public (get-symbol)
  (ok (var-get token-symbol))
)

(define-public (get-decimals)
  (ok TOKEN_DECIMALS)
)

(define-public (get-total-supply)
  (ok (var-get total-supply))
)

(define-public (get-token-uri)
  (ok (var-get token-uri))
)

(define-read-only (get-balance (account principal))
  (default-to u0 (get balance (map-get? balances { account: account })))
)

;; ===================================
;; TOKEN PURCHASE FUNCTIONS
;; ===================================

(define-public (purchase-tokens (amount uint))
  (let
    (
      (total-cost (* amount (var-get token-price)))
      (buyer tx-sender)
      (tx-id (+ (var-get tokens-sold) u1))
    )
    (asserts! (var-get sales-enabled) ERR_UNAUTHORIZED)
    (asserts! (>= amount MIN_PURCHASE_AMOUNT) ERR_INVALID_AMOUNT)
    (asserts! (<= (+ (var-get tokens-sold) amount) (var-get total-supply)) ERR_INSUFFICIENT_BALANCE)
    
    ;; Transfer STX payment to creator
    (try! (stx-transfer? total-cost buyer (var-get creator-address)))
    
    ;; Mint tokens to buyer
    (map-set balances { account: buyer } { balance: (+ (get-balance buyer) amount) })
    
    ;; Update sold counter
    (var-set tokens-sold (+ (var-get tokens-sold) amount))
    
    ;; Record purchase
    (map-set purchase-history
      { buyer: buyer, tx-id: tx-id }
      {
        amount: amount,
        price-paid: total-cost,
        purchase-block: block-height,
        purchase-method: "direct-purchase"
      }
    )
    
    ;; Update creator benefits
    (update-creator-benefits buyer amount)
    
    ;; Update governance weights
    (update-governance-weights buyer)
    
    (print {
      event: "token-purchase",
      buyer: buyer,
      amount: amount,
      cost: total-cost,
      block: block-height
    })
    
    (ok amount)
  )
)

;; ===================================
;; STAKING FUNCTIONS
;; ===================================

(define-public (stake-tokens (amount uint))
  (let
    (
      (staker tx-sender)
      (current-balance (get-balance staker))
      (existing-stake (default-to 
        { staked-amount: u0, stake-start-block: u0, last-reward-block: u0, accumulated-rewards: u0 }
        (map-get? staking-info { staker: staker })
      ))
    )
    (asserts! (var-get staking-enabled) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= amount current-balance) ERR_INSUFFICIENT_BALANCE)
    
    ;; Calculate pending rewards before updating stake
    (let ((pending-rewards (calculate-staking-rewards staker)))
      ;; Update staking info
      (map-set staking-info
        { staker: staker }
        {
          staked-amount: (+ (get staked-amount existing-stake) amount),
          stake-start-block: (if (is-eq (get staked-amount existing-stake) u0) block-height (get stake-start-block existing-stake)),
          last-reward-block: block-height,
          accumulated-rewards: (+ (get accumulated-rewards existing-stake) pending-rewards)
        }
      )
      
      ;; Lock tokens (remove from transferable balance)
      (map-set balances { account: staker } { balance: (- current-balance amount) })
      
      (print {
        event: "tokens-staked",
        staker: staker,
        amount: amount,
        total-staked: (+ (get staked-amount existing-stake) amount),
        block: block-height
      })
      
      (ok amount)
    )
  )
)

(define-public (unstake-tokens (amount uint))
  (let
    (
      (staker tx-sender)
      (stake-info (unwrap! (map-get? staking-info { staker: staker }) ERR_INSUFFICIENT_STAKE))
    )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= amount (get staked-amount stake-info)) ERR_INSUFFICIENT_STAKE)
    
    ;; Calculate and claim rewards
    (let ((pending-rewards (calculate-staking-rewards staker)))
      ;; Update staking info
      (map-set staking-info
        { staker: staker }
        (merge stake-info {
          staked-amount: (- (get staked-amount stake-info) amount),
          last-reward-block: block-height,
          accumulated-rewards: (+ (get accumulated-rewards stake-info) pending-rewards)
        })
      )
      
      ;; Return tokens to transferable balance
      (map-set balances { account: staker } { balance: (+ (get-balance staker) amount) })
      
      (print {
        event: "tokens-unstaked",
        staker: staker,
        amount: amount,
        rewards-earned: pending-rewards,
        block: block-height
      })
      
      (ok amount)
    )
  )
)

(define-public (claim-staking-rewards)
  (let
    (
      (staker tx-sender)
      (stake-info (unwrap! (map-get? staking-info { staker: staker }) ERR_INSUFFICIENT_STAKE))
      (pending-rewards (calculate-staking-rewards staker))
      (total-rewards (+ pending-rewards (get accumulated-rewards stake-info)))
    )
    (asserts! (> total-rewards u0) ERR_INVALID_AMOUNT)
    
    ;; Mint reward tokens
    (map-set balances { account: staker } { balance: (+ (get-balance staker) total-rewards) })
    
    ;; Update staking info
    (map-set staking-info
      { staker: staker }
      (merge stake-info {
        last-reward-block: block-height,
        accumulated-rewards: u0
      })
    )
    
    ;; Update total supply
    (var-set total-supply (+ (var-get total-supply) total-rewards))
    
    (print {
      event: "rewards-claimed",
      staker: staker,
      rewards: total-rewards,
      block: block-height
    })
    
    (ok total-rewards)
  )
)

;; ===================================
;; HELPER FUNCTIONS
;; ===================================

(define-private (set-balance (account principal) (new-balance uint))
  (if (is-eq new-balance u0)
    (begin
      (map-delete balances { account: account })
      (ok true)
    )
    (begin
      (map-set balances { account: account } { balance: new-balance })
      (ok true)
    )
  )
)

(define-private (calculate-staking-rewards (staker principal))
  (match (map-get? staking-info { staker: staker })
    stake-info
      (let
        (
          (blocks-staked (- block-height (get last-reward-block stake-info)))
          (staked-amount (get staked-amount stake-info))
          ;; Simplified reward calculation: rate per block
          (reward-per-block (/ (* staked-amount STAKING_REWARD_RATE) u52560)) ;; ~1 year in blocks
        )
        (* blocks-staked reward-per-block)
      )
    u0
  )
)

(define-private (update-creator-benefits (holder principal) (amount uint))
  (let
    (
      (current-benefits (default-to
        { access-level: u1, benefits-claimed: u0, last-interaction: u0, lifetime-purchases: u0 }
        (map-get? creator-benefits { holder: holder })
      ))
      (new-purchases (+ (get lifetime-purchases current-benefits) amount))
      (new-access-level (calculate-access-level new-purchases))
    )
    (map-set creator-benefits
      { holder: holder }
      (merge current-benefits {
        access-level: new-access-level,
        last-interaction: block-height,
        lifetime-purchases: new-purchases
      })
    )
  )
)

(define-private (calculate-access-level (total-purchases uint))
  (if (>= total-purchases u50000000) u5      ;; 50+ tokens = VIP
  (if (>= total-purchases u10000000) u4      ;; 10+ tokens = Premium
  (if (>= total-purchases u5000000) u3       ;; 5+ tokens = Gold
  (if (>= total-purchases u1000000) u2       ;; 1+ tokens = Silver
  u1))))                                     ;; < 1 token = Bronze
)

(define-private (update-governance-weights (voter principal))
  (let
    (
      (current-balance (get-balance voter))
      (staked-info (default-to
        { staked-amount: u0, stake-start-block: u0, last-reward-block: u0, accumulated-rewards: u0 }
        (map-get? staking-info { staker: voter })
      ))
      (voting-power (+ current-balance (* (get staked-amount staked-info) u2))) ;; Staked tokens count 2x
    )
    (map-set governance-weights
      { voter: voter }
      {
        voting-power: voting-power,
        delegated-to: none,
        proposals-voted: u0,
        last-vote-block: u0
      }
    )
  )
)

;; ===================================
;; ADMINISTRATIVE FUNCTIONS
;; ===================================

(define-public (set-token-price (new-price uint))
  (begin
    (asserts! (is-eq tx-sender (var-get creator-address)) ERR_UNAUTHORIZED)
    (asserts! (> new-price u0) ERR_INVALID_AMOUNT)
    (var-set token-price new-price)
    (ok true)
  )
)

(define-public (toggle-sales (enabled bool))
  (begin
    (asserts! (is-eq tx-sender (var-get creator-address)) ERR_UNAUTHORIZED)
    (var-set sales-enabled enabled)
    (ok true)
  )
)

(define-public (set-token-uri (new-uri (optional (string-utf8 256))))
  (begin
    (asserts! (is-eq tx-sender (var-get creator-address)) ERR_UNAUTHORIZED)
    (var-set token-uri new-uri)
    (ok true)
  )
)

;; ===================================
;; READ-ONLY FUNCTIONS
;; ===================================

(define-read-only (get-token-info)
  {
    name: (var-get token-name),
    symbol: (var-get token-symbol),
    decimals: TOKEN_DECIMALS,
    total-supply: (var-get total-supply),
    tokens-sold: (var-get tokens-sold),
    current-price: (var-get token-price),
    sales-enabled: (var-get sales-enabled),
    creator: (var-get creator-address)
  }
)

(define-read-only (get-holder-info (holder principal))
  (some {
    balance: (get-balance holder),
    staked-amount: (default-to u0 (get staked-amount (map-get? staking-info { staker: holder }))),
    access-level: (default-to u1 (get access-level (map-get? creator-benefits { holder: holder }))),
    voting-power: (default-to u0 (get voting-power (map-get? governance-weights { voter: holder })))
  })
)

(define-read-only (get-staking-info (staker principal))
  (map-get? staking-info { staker: staker })
)

(define-read-only (get-pending-rewards (staker principal))
  (calculate-staking-rewards staker)
)

