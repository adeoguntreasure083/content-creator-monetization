
;; Content Creator Monetization - Audience Engagement Contract
;; Track and incentivize audience engagement through gamified interactions

;; ===================================
;; CONSTANTS
;; ===================================

(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_INVALID_CONTENT (err u402))
(define-constant ERR_CONTENT_NOT_FOUND (err u403))
(define-constant ERR_ALREADY_ENGAGED (err u404))
(define-constant ERR_INSUFFICIENT_POINTS (err u405))
(define-constant ERR_INVALID_AMOUNT (err u406))
(define-constant ERR_QUEST_NOT_FOUND (err u407))
(define-constant ERR_QUEST_COMPLETED (err u408))
(define-constant ERR_QUEST_EXPIRED (err u409))
(define-constant ERR_INVALID_TIER (err u410))

(define-constant MAX_CONTENT_LENGTH u5000)
(define-constant MAX_COMMENT_LENGTH u500)
(define-constant BASE_ENGAGEMENT_POINTS u10)
(define-constant LIKE_POINTS u1)
(define-constant COMMENT_POINTS u5)
(define-constant SHARE_POINTS u3)
(define-constant SUBSCRIPTION_POINTS u50)
(define-constant DAILY_CHECKIN_POINTS u5)
(define-constant STREAK_MULTIPLIER u2)
(define-constant CONTRACT_OWNER tx-sender)

;; Tier thresholds for engagement levels
(define-constant BRONZE_TIER_THRESHOLD u100)
(define-constant SILVER_TIER_THRESHOLD u500)
(define-constant GOLD_TIER_THRESHOLD u2000)
(define-constant PLATINUM_TIER_THRESHOLD u10000)

;; ===================================
;; DATA VARIABLES
;; ===================================

(define-data-var content-counter uint u0)
(define-data-var quest-counter uint u0)
(define-data-var total-points-distributed uint u0)
(define-data-var engagement-active bool true)
(define-data-var minimum-quest-reward uint u10)

;; ===================================
;; DATA MAPS
;; ===================================

;; Content tracking and metrics
(define-map content-registry
  { content-id: uint }
  {
    creator: principal,
    title: (string-ascii 128),
    description: (string-ascii 512),
    content-type: (string-ascii 32),
    created-at: uint,
    total-likes: uint,
    total-comments: uint,
    total-shares: uint,
    engagement-score: uint,
    monetization-enabled: bool
  }
)

;; User engagement activities and history
(define-map user-engagements
  { user: principal, content-id: uint }
  {
    liked: bool,
    commented: bool,
    shared: bool,
    subscribed: bool,
    engagement-time: uint,
    points-earned: uint
  }
)

;; User comprehensive profiles and statistics
(define-map user-profiles
  { user: principal }
  {
    total-points: uint,
    current-tier: uint,
    tier-progress: uint,
    daily-streak: uint,
    last-checkin: uint,
    content-created: uint,
    engagements-made: uint,
    quests-completed: uint,
    total-rewards-earned: uint,
    reputation-score: uint
  }
)

;; Comments system with threading support
(define-map content-comments
  { content-id: uint, comment-id: uint }
  {
    commenter: principal,
    comment-text: (string-ascii 500),
    parent-comment: (optional uint),
    created-at: uint,
    likes: uint,
    reported: bool
  }
)

;; Engagement quests and challenges
(define-map engagement-quests
  { quest-id: uint }
  {
    title: (string-ascii 64),
    description: (string-ascii 256),
    quest-type: (string-ascii 32), ;; daily, weekly, special
    target-metric: (string-ascii 32), ;; likes, comments, shares, etc.
    target-amount: uint,
    reward-points: uint,
    start-block: uint,
    end-block: uint,
    active: bool,
    participants: uint,
    completions: uint
  }
)

;; User quest progress tracking
(define-map user-quest-progress
  { user: principal, quest-id: uint }
  {
    current-progress: uint,
    completed: bool,
    completion-date: (optional uint),
    reward-claimed: bool
  }
)

;; Achievement system for gamification
(define-map user-achievements
  { user: principal, achievement-id: uint }
  {
    achievement-name: (string-ascii 64),
    description: (string-ascii 128),
    earned-date: uint,
    points-reward: uint,
    rarity: (string-ascii 16) ;; common, rare, epic, legendary
  }
)

;; ===================================
;; CONTENT MANAGEMENT FUNCTIONS
;; ===================================

(define-public (create-content 
    (title (string-ascii 128))
    (description (string-ascii 512))
    (content-type (string-ascii 32))
  )
  (let
    (
      (content-id (+ (var-get content-counter) u1))
      (creator tx-sender)
    )
    (asserts! (var-get engagement-active) ERR_UNAUTHORIZED)
    (asserts! (> (len title) u0) ERR_INVALID_CONTENT)
    (asserts! (> (len description) u0) ERR_INVALID_CONTENT)
    
    ;; Create content entry
    (map-set content-registry
      { content-id: content-id }
      {
        creator: creator,
        title: title,
        description: description,
        content-type: content-type,
        created-at: block-height,
        total-likes: u0,
        total-comments: u0,
        total-shares: u0,
        engagement-score: u0,
        monetization-enabled: false
      }
    )
    
    ;; Update creator stats
    (update-creator-content-stats creator)
    
    ;; Award creation points
    (award-engagement-points creator BASE_ENGAGEMENT_POINTS "content-creation")
    
    (var-set content-counter content-id)
    
    (print {
      event: "content-created",
      content-id: content-id,
      creator: creator,
      title: title,
      block: block-height
    })
    
    (ok content-id)
  )
)

(define-public (engage-with-content 
    (content-id uint)
    (engagement-type (string-ascii 16)) ;; like, comment, share, subscribe
    (comment-text (optional (string-ascii 500)))
  )
  (let
    (
      (content-info (unwrap! (map-get? content-registry { content-id: content-id }) ERR_CONTENT_NOT_FOUND))
      (user tx-sender)
      (existing-engagement (default-to
        { liked: false, commented: false, shared: false, subscribed: false, engagement-time: u0, points-earned: u0 }
        (map-get? user-engagements { user: user, content-id: content-id })
      ))
    )
    (asserts! (var-get engagement-active) ERR_UNAUTHORIZED)
    (asserts! (not (is-eq user (get creator content-info))) ERR_UNAUTHORIZED)
    
    ;; Process different engagement types
    (if (is-eq engagement-type "like")
      (process-like-engagement content-id user existing-engagement content-info)
    (if (is-eq engagement-type "comment")
      (process-comment-engagement content-id user existing-engagement content-info comment-text)
    (if (is-eq engagement-type "share")
      (process-share-engagement content-id user existing-engagement content-info)
    (if (is-eq engagement-type "subscribe")
      (process-subscription-engagement content-id user existing-engagement content-info)
      ERR_INVALID_CONTENT
    ))))
  )
)

;; ===================================
;; ENGAGEMENT PROCESSING FUNCTIONS
;; ===================================

(define-private (process-like-engagement 
    (content-id uint)
    (user principal)
    (existing-engagement { liked: bool, commented: bool, shared: bool, subscribed: bool, engagement-time: uint, points-earned: uint })
    (content-info { creator: principal, title: (string-ascii 128), description: (string-ascii 512), content-type: (string-ascii 32), created-at: uint, total-likes: uint, total-comments: uint, total-shares: uint, engagement-score: uint, monetization-enabled: bool })
  )
  (begin
    (asserts! (not (get liked existing-engagement)) ERR_ALREADY_ENGAGED)
    
    ;; Update user engagement
    (map-set user-engagements
      { user: user, content-id: content-id }
      (merge existing-engagement {
        liked: true,
        engagement-time: block-height,
        points-earned: (+ (get points-earned existing-engagement) LIKE_POINTS)
      })
    )
    
    ;; Update content metrics
    (map-set content-registry
      { content-id: content-id }
      (merge content-info {
        total-likes: (+ (get total-likes content-info) u1),
        engagement-score: (+ (get engagement-score content-info) LIKE_POINTS)
      })
    )
    
    ;; Award points to user
    (award-engagement-points user LIKE_POINTS "like")
    
    (print {
      event: "content-liked",
      user: user,
      content-id: content-id,
      points-earned: LIKE_POINTS,
      block: block-height
    })
    
    (ok true)
  )
)

(define-private (process-comment-engagement 
    (content-id uint)
    (user principal)
    (existing-engagement { liked: bool, commented: bool, shared: bool, subscribed: bool, engagement-time: uint, points-earned: uint })
    (content-info { creator: principal, title: (string-ascii 128), description: (string-ascii 512), content-type: (string-ascii 32), created-at: uint, total-likes: uint, total-comments: uint, total-shares: uint, engagement-score: uint, monetization-enabled: bool })
    (comment-text (optional (string-ascii 500)))
  )
  (let
    (
      (comment-content (unwrap! comment-text ERR_INVALID_CONTENT))
      (comment-id (+ (get total-comments content-info) u1))
    )
    (asserts! (> (len comment-content) u0) ERR_INVALID_CONTENT)
    (asserts! (<= (len comment-content) MAX_COMMENT_LENGTH) ERR_INVALID_CONTENT)
    
    ;; Create comment entry
    (map-set content-comments
      { content-id: content-id, comment-id: comment-id }
      {
        commenter: user,
        comment-text: comment-content,
        parent-comment: none,
        created-at: block-height,
        likes: u0,
        reported: false
      }
    )
    
    ;; Update user engagement
    (map-set user-engagements
      { user: user, content-id: content-id }
      (merge existing-engagement {
        commented: true,
        engagement-time: block-height,
        points-earned: (+ (get points-earned existing-engagement) COMMENT_POINTS)
      })
    )
    
    ;; Update content metrics
    (map-set content-registry
      { content-id: content-id }
      (merge content-info {
        total-comments: (+ (get total-comments content-info) u1),
        engagement-score: (+ (get engagement-score content-info) COMMENT_POINTS)
      })
    )
    
    ;; Award points to user
    (award-engagement-points user COMMENT_POINTS "comment")
    
    (print {
      event: "content-commented",
      user: user,
      content-id: content-id,
      comment-id: comment-id,
      points-earned: COMMENT_POINTS,
      block: block-height
    })
    
    (ok true)
  )
)

(define-private (process-share-engagement 
    (content-id uint)
    (user principal)
    (existing-engagement { liked: bool, commented: bool, shared: bool, subscribed: bool, engagement-time: uint, points-earned: uint })
    (content-info { creator: principal, title: (string-ascii 128), description: (string-ascii 512), content-type: (string-ascii 32), created-at: uint, total-likes: uint, total-comments: uint, total-shares: uint, engagement-score: uint, monetization-enabled: bool })
  )
  (begin
    (asserts! (not (get shared existing-engagement)) ERR_ALREADY_ENGAGED)
    
    ;; Update user engagement
    (map-set user-engagements
      { user: user, content-id: content-id }
      (merge existing-engagement {
        shared: true,
        engagement-time: block-height,
        points-earned: (+ (get points-earned existing-engagement) SHARE_POINTS)
      })
    )
    
    ;; Update content metrics
    (map-set content-registry
      { content-id: content-id }
      (merge content-info {
        total-shares: (+ (get total-shares content-info) u1),
        engagement-score: (+ (get engagement-score content-info) SHARE_POINTS)
      })
    )
    
    ;; Award points to user
    (award-engagement-points user SHARE_POINTS "share")
    
    (print {
      event: "content-shared",
      user: user,
      content-id: content-id,
      points-earned: SHARE_POINTS,
      block: block-height
    })
    
    (ok true)
  )
)

(define-private (process-subscription-engagement 
    (content-id uint)
    (user principal)
    (existing-engagement { liked: bool, commented: bool, shared: bool, subscribed: bool, engagement-time: uint, points-earned: uint })
    (content-info { creator: principal, title: (string-ascii 128), description: (string-ascii 512), content-type: (string-ascii 32), created-at: uint, total-likes: uint, total-comments: uint, total-shares: uint, engagement-score: uint, monetization-enabled: bool })
  )
  (begin
    (asserts! (not (get subscribed existing-engagement)) ERR_ALREADY_ENGAGED)
    
    ;; Update user engagement
    (map-set user-engagements
      { user: user, content-id: content-id }
      (merge existing-engagement {
        subscribed: true,
        engagement-time: block-height,
        points-earned: (+ (get points-earned existing-engagement) SUBSCRIPTION_POINTS)
      })
    )
    
    ;; Award points to user
    (award-engagement-points user SUBSCRIPTION_POINTS "subscription")
    
    (print {
      event: "creator-subscribed",
      user: user,
      creator: (get creator content-info),
      points-earned: SUBSCRIPTION_POINTS,
      block: block-height
    })
    
    (ok true)
  )
)

;; ===================================
;; POINTS AND REWARDS SYSTEM
;; ===================================

(define-private (award-engagement-points (user principal) (points uint) (activity (string-ascii 32)))
  (let
    (
      (current-profile (get-or-create-user-profile user))
      (new-total (+ (get total-points current-profile) points))
      (current-tier (get current-tier current-profile))
      (new-tier (calculate-user-tier new-total))
      (tier-changed (not (is-eq current-tier new-tier)))
    )
    ;; Update user profile
    (map-set user-profiles
      { user: user }
      (merge current-profile {
        total-points: new-total,
        current-tier: new-tier,
        tier-progress: (calculate-tier-progress new-total new-tier),
        engagements-made: (+ (get engagements-made current-profile) u1),
        total-rewards-earned: (+ (get total-rewards-earned current-profile) points)
      })
    )
    
    ;; Update global statistics
    (var-set total-points-distributed (+ (var-get total-points-distributed) points))
    
    ;; Handle tier change
    (if tier-changed
      (handle-tier-change user new-tier)
      true
    )
    
    true
  )
)

(define-private (get-or-create-user-profile (user principal))
  (default-to
    {
      total-points: u0,
      current-tier: u0,
      tier-progress: u0,
      daily-streak: u0,
      last-checkin: u0,
      content-created: u0,
      engagements-made: u0,
      quests-completed: u0,
      total-rewards-earned: u0,
      reputation-score: u100
    }
    (map-get? user-profiles { user: user })
  )
)

(define-private (calculate-user-tier (total-points uint))
  (if (>= total-points PLATINUM_TIER_THRESHOLD) u4  ;; Platinum
  (if (>= total-points GOLD_TIER_THRESHOLD) u3      ;; Gold
  (if (>= total-points SILVER_TIER_THRESHOLD) u2    ;; Silver
  (if (>= total-points BRONZE_TIER_THRESHOLD) u1    ;; Bronze
  u0))))                                            ;; No tier
)

(define-private (calculate-tier-progress (total-points uint) (tier uint))
  (if (is-eq tier u4) u0  ;; Max tier
  (if (is-eq tier u3) (- total-points GOLD_TIER_THRESHOLD)
  (if (is-eq tier u2) (- total-points SILVER_TIER_THRESHOLD)
  (if (is-eq tier u1) (- total-points BRONZE_TIER_THRESHOLD)
  total-points))))
)

(define-private (handle-tier-change (user principal) (new-tier uint))
  (begin
    ;; Award tier upgrade bonus
    (let ((bonus-points (* new-tier u25)))
      (print {
        event: "tier-upgraded",
        user: user,
        new-tier: new-tier,
        bonus-points: bonus-points,
        block: block-height
      })
    )
    true
  )
)

;; ===================================
;; QUEST SYSTEM FUNCTIONS
;; ===================================

(define-public (create-engagement-quest
    (title (string-ascii 64))
    (description (string-ascii 256))
    (quest-type (string-ascii 32))
    (target-metric (string-ascii 32))
    (target-amount uint)
    (reward-points uint)
    (duration-blocks uint)
  )
  (let
    (
      (quest-id (+ (var-get quest-counter) u1))
      (start-block block-height)
      (end-block (+ block-height duration-blocks))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> target-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= reward-points (var-get minimum-quest-reward)) ERR_INVALID_AMOUNT)
    
    (map-set engagement-quests
      { quest-id: quest-id }
      {
        title: title,
        description: description,
        quest-type: quest-type,
        target-metric: target-metric,
        target-amount: target-amount,
        reward-points: reward-points,
        start-block: start-block,
        end-block: end-block,
        active: true,
        participants: u0,
        completions: u0
      }
    )
    
    (var-set quest-counter quest-id)
    
    (print {
      event: "quest-created",
      quest-id: quest-id,
      title: title,
      reward-points: reward-points,
      duration-blocks: duration-blocks,
      block: block-height
    })
    
    (ok quest-id)
  )
)

;; ===================================
;; UTILITY FUNCTIONS
;; ===================================

(define-private (update-creator-content-stats (creator principal))
  (let
    (
      (current-profile (get-or-create-user-profile creator))
    )
    (map-set user-profiles
      { user: creator }
      (merge current-profile {
        content-created: (+ (get content-created current-profile) u1)
      })
    )
  )
)

;; ===================================
;; ADMINISTRATIVE FUNCTIONS
;; ===================================

(define-public (toggle-engagement-system (active bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set engagement-active active)
    (ok true)
  )
)

(define-public (set-minimum-quest-reward (new-minimum uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> new-minimum u0) ERR_INVALID_AMOUNT)
    (var-set minimum-quest-reward new-minimum)
    (ok true)
  )
)

;; ===================================
;; READ-ONLY FUNCTIONS
;; ===================================

(define-read-only (get-content-info (content-id uint))
  (map-get? content-registry { content-id: content-id })
)

(define-read-only (get-user-profile (user principal))
  (map-get? user-profiles { user: user })
)

(define-read-only (get-user-engagement (user principal) (content-id uint))
  (map-get? user-engagements { user: user, content-id: content-id })
)

(define-read-only (get-content-comment (content-id uint) (comment-id uint))
  (map-get? content-comments { content-id: content-id, comment-id: comment-id })
)

(define-read-only (get-quest-info (quest-id uint))
  (map-get? engagement-quests { quest-id: quest-id })
)

(define-read-only (get-user-quest-progress (user principal) (quest-id uint))
  (map-get? user-quest-progress { user: user, quest-id: quest-id })
)

(define-read-only (get-platform-stats)
  {
    total-content: (var-get content-counter),
    total-quests: (var-get quest-counter),
    total-points-distributed: (var-get total-points-distributed),
    engagement-active: (var-get engagement-active),
    minimum-quest-reward: (var-get minimum-quest-reward)
  }
)

(define-read-only (calculate-engagement-score (content-id uint))
  (match (map-get? content-registry { content-id: content-id })
    content-info
      (let
        (
          (likes (get total-likes content-info))
          (comments (get total-comments content-info))
          (shares (get total-shares content-info))
          (weighted-score (+ (* likes LIKE_POINTS) (* comments COMMENT_POINTS) (* shares SHARE_POINTS)))
        )
        (some weighted-score)
      )
    none
  )
)

(define-read-only (get-content-count)
  (var-get content-counter)
)

(define-read-only (is-engagement-active)
  (var-get engagement-active)
)

