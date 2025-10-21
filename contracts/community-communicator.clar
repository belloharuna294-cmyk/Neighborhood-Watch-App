;; Community Communicator Smart Contract
;; Facilitates secure communication between neighbors and local authorities
;; with message threading, emergency broadcasts, and moderation features

;; =================================
;; CONSTANTS AND ERROR CODES
;; =================================

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_MESSAGE_NOT_FOUND (err u201))
(define-constant ERR_INVALID_MESSAGE_TYPE (err u202))
(define-constant ERR_MESSAGE_TOO_LONG (err u203))
(define-constant ERR_THREAD_NOT_FOUND (err u204))
(define-constant ERR_ALREADY_RESPONDED (err u205))
(define-constant ERR_INVALID_RECIPIENT (err u206))
(define-constant ERR_USER_MUTED (err u207))
(define-constant ERR_EMERGENCY_ONLY (err u208))
(define-constant ERR_THREAD_LOCKED (err u209))
(define-constant ERR_INVALID_PRIORITY (err u210))

;; Message type constants
(define-constant MSG_TYPE_ANNOUNCEMENT u0)
(define-constant MSG_TYPE_ALERT u1)
(define-constant MSG_TYPE_DISCUSSION u2)
(define-constant MSG_TYPE_EMERGENCY u3)
(define-constant MSG_TYPE_DIRECT u4)
(define-constant MSG_TYPE_RESPONSE u5)

;; Priority levels
(define-constant PRIORITY_LOW u0)
(define-constant PRIORITY_NORMAL u1)
(define-constant PRIORITY_HIGH u2)
(define-constant PRIORITY_EMERGENCY u3)

;; Role constants
(define-constant ROLE_RESIDENT u0)
(define-constant ROLE_MODERATOR u1)
(define-constant ROLE_AUTHORITY u2)
(define-constant ROLE_ADMIN u3)

;; Message limits
(define-constant MAX_MESSAGE_LENGTH u1000)
(define-constant MAX_THREAD_DEPTH u10)

;; =================================
;; DATA STRUCTURES
;; =================================

;; Main message structure
(define-map messages
  { message-id: uint }
  {
    sender: principal,
    recipient: (optional principal),
    message-type: uint,
    priority: uint,
    content: (string-utf8 1000),
    timestamp: uint,
    thread-id: (optional uint),
    parent-message-id: (optional uint),
    is-emergency: bool,
    is-broadcast: bool,
    response-count: uint,
    acknowledgment-count: uint,
    status: uint
  }
)

;; Thread management
(define-map message-threads
  { thread-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    category: (string-ascii 50),
    created-at: uint,
    last-activity: uint,
    message-count: uint,
    participant-count: uint,
    is-locked: bool,
    is-pinned: bool
  }
)

;; User roles and permissions
(define-map user-roles
  { user: principal }
  {
    role: uint,
    verified: bool,
    muted-until: (optional uint),
    join-date: uint,
    message-count: uint,
    reputation: uint
  }
)

;; Message responses and acknowledgments
(define-map message-responses
  { message-id: uint, responder: principal }
  {
    response-type: uint,
    timestamp: uint,
    acknowledged: bool
  }
)

;; Emergency broadcast recipients
(define-map emergency-contacts
  { contact-id: uint }
  {
    contact-address: principal,
    contact-type: uint,
    is-active: bool,
    notification-preference: uint
  }
)

;; Community announcements
(define-map community-announcements
  { announcement-id: uint }
  {
    title: (string-ascii 100),
    content: (string-utf8 500),
    author: principal,
    created-at: uint,
    expires-at: (optional uint),
    priority: uint,
    view-count: uint,
    is-active: bool
  }
)

;; =================================
;; DATA VARIABLES
;; =================================

;; Counters and state
(define-data-var next-message-id uint u1)
(define-data-var next-thread-id uint u1)
(define-data-var next-announcement-id uint u1)
(define-data-var next-contact-id uint u1)
(define-data-var contract-owner principal tx-sender)
(define-data-var emergency-mode bool false)
(define-data-var total-messages uint u0)
(define-data-var moderation-enabled bool true)

;; =================================
;; PRIVATE HELPER FUNCTIONS
;; =================================

;; Validate message type
(define-private (is-valid-message-type (msg-type uint))
  (<= msg-type MSG_TYPE_RESPONSE)
)

;; Validate priority level
(define-private (is-valid-priority (priority uint))
  (<= priority PRIORITY_EMERGENCY)
)

;; Check if user has sufficient role
(define-private (has-role-or-higher (user principal) (required-role uint))
  (match (map-get? user-roles { user: user })
    user-data (>= (get role user-data) required-role)
    false
  )
)

;; Check if user is muted
(define-private (is-user-muted (user principal))
  (match (map-get? user-roles { user: user })
    user-data 
      (match (get muted-until user-data)
        mute-block (> mute-block stacks-block-height)
        false
      )
    false
  )
)

;; Update user statistics
(define-private (update-user-stats (user principal) (message-increment uint))
  (let (
    (current-role (default-to 
      { role: ROLE_RESIDENT, verified: false, muted-until: none, join-date: stacks-block-height, message-count: u0, reputation: u0 }
      (map-get? user-roles { user: user })
    ))
    (new-message-count (+ (get message-count current-role) message-increment))
  )
    (map-set user-roles { user: user }
      (merge current-role {
        message-count: new-message-count,
        reputation: (+ (get reputation current-role) message-increment)
      })
    )
  )
)

;; =================================
;; PUBLIC FUNCTIONS - MESSAGING
;; =================================

;; Send a message
(define-public (send-message
  (recipient (optional principal))
  (message-type uint)
  (priority uint)
  (content (string-utf8 1000))
  (thread-id (optional uint))
)
  (let (
    (message-id (var-get next-message-id))
  )
    ;; Validation checks
    (asserts! (is-valid-message-type message-type) ERR_INVALID_MESSAGE_TYPE)
    (asserts! (is-valid-priority priority) ERR_INVALID_PRIORITY)
    (asserts! (not (is-user-muted tx-sender)) ERR_USER_MUTED)
    (asserts! (<= (len content) MAX_MESSAGE_LENGTH) ERR_MESSAGE_TOO_LONG)
    
    ;; Emergency messages require special authorization
    (if (is-eq message-type MSG_TYPE_EMERGENCY)
      (asserts! (has-role-or-higher tx-sender ROLE_AUTHORITY) ERR_EMERGENCY_ONLY)
      true
    )
    
    ;; Check thread exists if specified
    (if (is-some thread-id)
      (let (
        (thread-data (unwrap! (map-get? message-threads { thread-id: (unwrap-panic thread-id) }) ERR_THREAD_NOT_FOUND))
      )
        (asserts! (not (get is-locked thread-data)) ERR_THREAD_LOCKED)
        true
      )
      true
    )
    
    ;; Store message
    (map-set messages { message-id: message-id } {
      sender: tx-sender,
      recipient: recipient,
      message-type: message-type,
      priority: priority,
      content: content,
      timestamp: stacks-block-height,
      thread-id: thread-id,
      parent-message-id: none,
      is-emergency: (is-eq message-type MSG_TYPE_EMERGENCY),
      is-broadcast: (is-none recipient),
      response-count: u0,
      acknowledgment-count: u0,
      status: u0
    })
    
    ;; Update counters
    (var-set next-message-id (+ message-id u1))
    (var-set total-messages (+ (var-get total-messages) u1))
    
    ;; Update thread if applicable
    (if (is-some thread-id)
      (let (
        (tid (unwrap-panic thread-id))
        (thread-data (unwrap-panic (map-get? message-threads { thread-id: tid })))
      )
        (map-set message-threads { thread-id: tid }
          (merge thread-data {
            last-activity: stacks-block-height,
            message-count: (+ (get message-count thread-data) u1)
          })
        )
      )
      true
    )
    
    ;; Update user statistics
    (update-user-stats tx-sender u1)
    
    ;; Set emergency mode if emergency message
    (if (is-eq message-type MSG_TYPE_EMERGENCY)
      (var-set emergency-mode true)
      true
    )
    
    (ok message-id)
  )
)

;; Reply to a message
(define-public (reply-to-message
  (parent-message-id uint)
  (content (string-utf8 1000))
)
  (let (
    (message-id (var-get next-message-id))
    (parent-message (unwrap! (map-get? messages { message-id: parent-message-id }) ERR_MESSAGE_NOT_FOUND))
  )
    ;; Validation
    (asserts! (not (is-user-muted tx-sender)) ERR_USER_MUTED)
    (asserts! (<= (len content) MAX_MESSAGE_LENGTH) ERR_MESSAGE_TOO_LONG)
    
    ;; Create reply message
    (map-set messages { message-id: message-id } {
      sender: tx-sender,
      recipient: (some (get sender parent-message)),
      message-type: MSG_TYPE_RESPONSE,
      priority: PRIORITY_NORMAL,
      content: content,
      timestamp: stacks-block-height,
      thread-id: (get thread-id parent-message),
      parent-message-id: (some parent-message-id),
      is-emergency: false,
      is-broadcast: false,
      response-count: u0,
      acknowledgment-count: u0,
      status: u0
    })
    
    ;; Update parent message response count
    (map-set messages { message-id: parent-message-id }
      (merge parent-message {
        response-count: (+ (get response-count parent-message) u1)
      })
    )
    
    ;; Update counters and user stats
    (var-set next-message-id (+ message-id u1))
    (var-set total-messages (+ (var-get total-messages) u1))
    (update-user-stats tx-sender u1)
    
    (ok message-id)
  )
)

;; Create a discussion thread
(define-public (create-thread
  (title (string-ascii 100))
  (category (string-ascii 50))
  (initial-message (string-utf8 1000))
)
  (let (
    (thread-id (var-get next-thread-id))
    (message-id (var-get next-message-id))
  )
    (asserts! (not (is-user-muted tx-sender)) ERR_USER_MUTED)
    
    ;; Create thread
    (map-set message-threads { thread-id: thread-id } {
      creator: tx-sender,
      title: title,
      category: category,
      created-at: stacks-block-height,
      last-activity: stacks-block-height,
      message-count: u1,
      participant-count: u1,
      is-locked: false,
      is-pinned: false
    })
    
    ;; Create initial message
    (map-set messages { message-id: message-id } {
      sender: tx-sender,
      recipient: none,
      message-type: MSG_TYPE_DISCUSSION,
      priority: PRIORITY_NORMAL,
      content: initial-message,
      timestamp: stacks-block-height,
      thread-id: (some thread-id),
      parent-message-id: none,
      is-emergency: false,
      is-broadcast: true,
      response-count: u0,
      acknowledgment-count: u0,
      status: u0
    })
    
    ;; Update counters
    (var-set next-thread-id (+ thread-id u1))
    (var-set next-message-id (+ message-id u1))
    (var-set total-messages (+ (var-get total-messages) u1))
    
    ;; Update user stats
    (update-user-stats tx-sender u1)
    
    (ok { thread-id: thread-id, message-id: message-id })
  )
)

;; Acknowledge a message
(define-public (acknowledge-message (message-id uint))
  (let (
    (message-data (unwrap! (map-get? messages { message-id: message-id }) ERR_MESSAGE_NOT_FOUND))
    (response-key { message-id: message-id, responder: tx-sender })
  )
    ;; Check if already acknowledged
    (asserts! (is-none (map-get? message-responses response-key)) ERR_ALREADY_RESPONDED)
    
    ;; Record acknowledgment
    (map-set message-responses response-key {
      response-type: u1,
      timestamp: stacks-block-height,
      acknowledged: true
    })
    
    ;; Update message acknowledgment count
    (map-set messages { message-id: message-id }
      (merge message-data {
        acknowledgment-count: (+ (get acknowledgment-count message-data) u1)
      })
    )
    
    (ok true)
  )
)

;; =================================
;; READ-ONLY FUNCTIONS - DATA RETRIEVAL
;; =================================

;; Get message details
(define-read-only (get-message (message-id uint))
  (map-get? messages { message-id: message-id })
)

;; Get thread details
(define-read-only (get-thread (thread-id uint))
  (map-get? message-threads { thread-id: thread-id })
)

;; Get user role information
(define-read-only (get-user-role (user principal))
  (map-get? user-roles { user: user })
)

;; Get announcement details
(define-read-only (get-announcement (announcement-id uint))
  (map-get? community-announcements { announcement-id: announcement-id })
)

;; Check if user has acknowledged message
(define-read-only (has-acknowledged (message-id uint) (user principal))
  (is-some (map-get? message-responses { message-id: message-id, responder: user }))
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-messages: (var-get total-messages),
    next-message-id: (var-get next-message-id),
    next-thread-id: (var-get next-thread-id),
    emergency-mode: (var-get emergency-mode),
    moderation-enabled: (var-get moderation-enabled)
  }
)

;; =================================
;; ADMIN FUNCTIONS
;; =================================

;; Set user role
(define-public (set-user-role (user principal) (new-role uint))
  (begin
    (asserts! (has-role-or-higher tx-sender ROLE_ADMIN) ERR_NOT_AUTHORIZED)
    (let (
      (current-data (default-to 
        { role: ROLE_RESIDENT, verified: false, muted-until: none, join-date: stacks-block-height, message-count: u0, reputation: u0 }
        (map-get? user-roles { user: user })
      ))
    )
      (map-set user-roles { user: user }
        (merge current-data { role: new-role, verified: true })
      )
    )
    (ok true)
  )
)

;; Mute user
(define-public (mute-user (user principal) (duration uint))
  (begin
    (asserts! (has-role-or-higher tx-sender ROLE_MODERATOR) ERR_NOT_AUTHORIZED)
    (let (
      (current-data (default-to 
        { role: ROLE_RESIDENT, verified: false, muted-until: none, join-date: stacks-block-height, message-count: u0, reputation: u0 }
        (map-get? user-roles { user: user })
      ))
    )
      (map-set user-roles { user: user }
        (merge current-data { muted-until: (some (+ stacks-block-height duration)) })
      )
    )
    (ok true)
  )
)

;; Lock thread
(define-public (lock-thread (thread-id uint))
  (begin
    (asserts! (has-role-or-higher tx-sender ROLE_MODERATOR) ERR_NOT_AUTHORIZED)
    (let (
      (thread-data (unwrap! (map-get? message-threads { thread-id: thread-id }) ERR_THREAD_NOT_FOUND))
    )
      (map-set message-threads { thread-id: thread-id }
        (merge thread-data { is-locked: true })
      )
    )
    (ok true)
  )
)

;; Clear emergency mode
(define-public (clear-emergency-mode)
  (begin
    (asserts! (has-role-or-higher tx-sender ROLE_AUTHORITY) ERR_NOT_AUTHORIZED)
    (var-set emergency-mode false)
    (ok true)
  )
)

;; title: community-communicator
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

