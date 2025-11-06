;; agenda-enforcer
;; Blocks meeting invitations without crisp agenda and owner

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-agenda (err u103))
(define-constant err-invalid-owner (err u104))
(define-constant err-already-approved (err u105))
(define-constant err-already-rejected (err u106))
(define-constant err-unauthorized (err u107))
(define-constant err-invalid-status (err u108))

;; Minimum agenda length requirement (characters)
(define-constant min-agenda-length u20)

;; Meeting status types
(define-constant status-pending u0)
(define-constant status-approved u1)
(define-constant status-rejected u2)

;; Data vars
(define-data-var meeting-counter uint u0)
(define-data-var total-approved uint u0)
(define-data-var total-rejected uint u0)

;; Meeting request structure
(define-map meeting-requests
  uint
  {
    title: (string-ascii 100),
    agenda: (string-utf8 500),
    owner: principal,
    requester: principal,
    status: uint,
    created-at: uint,
    reviewed-at: uint,
    reviewer: (optional principal)
  }
)

;; Track meeting participants
(define-map meeting-participants
  { meeting-id: uint, participant: principal }
  { added-at: uint, role: (string-ascii 20) }
)

;; Track user's meeting requests
(define-map user-meetings
  { user: principal, meeting-id: uint }
  bool
)

;; Meeting statistics per user
(define-map user-stats
  principal
  {
    total-requested: uint,
    total-owned: uint,
    approved-count: uint,
    rejected-count: uint
  }
)

;; Read-only functions

(define-read-only (get-meeting (meeting-id uint))
  (map-get? meeting-requests meeting-id)
)

(define-read-only (get-meeting-counter)
  (var-get meeting-counter)
)

(define-read-only (get-total-approved)
  (var-get total-approved)
)

(define-read-only (get-total-rejected)
  (var-get total-rejected)
)

(define-read-only (get-user-stats (user principal))
  (default-to 
    { total-requested: u0, total-owned: u0, approved-count: u0, rejected-count: u0 }
    (map-get? user-stats user)
  )
)

(define-read-only (is-participant (meeting-id uint) (user principal))
  (is-some (map-get? meeting-participants { meeting-id: meeting-id, participant: user }))
)

(define-read-only (get-participant-info (meeting-id uint) (user principal))
  (map-get? meeting-participants { meeting-id: meeting-id, participant: user })
)

(define-read-only (validate-agenda (agenda (string-utf8 500)))
  (>= (len agenda) min-agenda-length)
)

;; Private functions

(define-private (increment-user-stat (user principal) (stat-type (string-ascii 20)))
  (let ((current-stats (get-user-stats user)))
    (if (is-eq stat-type "requested")
      (map-set user-stats user (merge current-stats { total-requested: (+ (get total-requested current-stats) u1) }))
      (if (is-eq stat-type "owned")
        (map-set user-stats user (merge current-stats { total-owned: (+ (get total-owned current-stats) u1) }))
        (if (is-eq stat-type "approved")
          (map-set user-stats user (merge current-stats { approved-count: (+ (get approved-count current-stats) u1) }))
          (if (is-eq stat-type "rejected")
            (map-set user-stats user (merge current-stats { rejected-count: (+ (get rejected-count current-stats) u1) }))
            true
          )
        )
      )
    )
  )
)

;; Public functions

(define-public (submit-meeting-request 
  (title (string-ascii 100))
  (agenda (string-utf8 500))
  (owner principal))
  (let
    (
      (meeting-id (+ (var-get meeting-counter) u1))
      (current-block stacks-block-height)
    )
    ;; Validate agenda length
    (asserts! (>= (len agenda) min-agenda-length) err-invalid-agenda)
    
    ;; Validate owner is not zero address
    (asserts! (not (is-eq owner contract-owner)) err-invalid-owner)
    
    ;; Create meeting request
    (map-set meeting-requests meeting-id {
      title: title,
      agenda: agenda,
      owner: owner,
      requester: tx-sender,
      status: status-pending,
      created-at: current-block,
      reviewed-at: u0,
      reviewer: none
    })
    
    ;; Track user meeting
    (map-set user-meetings { user: tx-sender, meeting-id: meeting-id } true)
    
    ;; Update counters
    (var-set meeting-counter meeting-id)
    
    ;; Update user stats
    (increment-user-stat tx-sender "requested")
    (increment-user-stat owner "owned")
    
    (ok meeting-id)
  )
)

(define-public (approve-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (get-meeting meeting-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Check meeting exists and is pending
    (asserts! (is-eq (get status meeting) status-pending) err-invalid-status)
    
    ;; Only owner or contract owner can approve
    (asserts! 
      (or (is-eq tx-sender (get owner meeting)) (is-eq tx-sender contract-owner))
      err-unauthorized
    )
    
    ;; Update meeting status
    (map-set meeting-requests meeting-id
      (merge meeting {
        status: status-approved,
        reviewed-at: current-block,
        reviewer: (some tx-sender)
      })
    )
    
    ;; Update counters
    (var-set total-approved (+ (var-get total-approved) u1))
    
    ;; Update requester stats
    (increment-user-stat (get requester meeting) "approved")
    
    (ok true)
  )
)

(define-public (reject-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (get-meeting meeting-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Check meeting exists and is pending
    (asserts! (is-eq (get status meeting) status-pending) err-invalid-status)
    
    ;; Only owner or contract owner can reject
    (asserts! 
      (or (is-eq tx-sender (get owner meeting)) (is-eq tx-sender contract-owner))
      err-unauthorized
    )
    
    ;; Update meeting status
    (map-set meeting-requests meeting-id
      (merge meeting {
        status: status-rejected,
        reviewed-at: current-block,
        reviewer: (some tx-sender)
      })
    )
    
    ;; Update counters
    (var-set total-rejected (+ (var-get total-rejected) u1))
    
    ;; Update requester stats
    (increment-user-stat (get requester meeting) "rejected")
    
    (ok true)
  )
)

(define-public (add-participant 
  (meeting-id uint)
  (participant principal)
  (role (string-ascii 20)))
  (let
    (
      (meeting (unwrap! (get-meeting meeting-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Only meeting owner or requester can add participants
    (asserts! 
      (or 
        (is-eq tx-sender (get owner meeting))
        (is-eq tx-sender (get requester meeting))
      )
      err-unauthorized
    )
    
    ;; Add participant
    (map-set meeting-participants
      { meeting-id: meeting-id, participant: participant }
      { added-at: current-block, role: role }
    )
    
    (ok true)
  )
)

(define-public (remove-participant (meeting-id uint) (participant principal))
  (let
    (
      (meeting (unwrap! (get-meeting meeting-id) err-not-found))
    )
    ;; Only meeting owner or requester can remove participants
    (asserts! 
      (or 
        (is-eq tx-sender (get owner meeting))
        (is-eq tx-sender (get requester meeting))
      )
      err-unauthorized
    )
    
    ;; Remove participant
    (map-delete meeting-participants { meeting-id: meeting-id, participant: participant })
    
    (ok true)
  )
)

