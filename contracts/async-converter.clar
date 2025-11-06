;; async-converter
;; Generates docs/Loom prompts and tight decision windows

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-type (err u203))
(define-constant err-invalid-deadline (err u204))
(define-constant err-deadline-passed (err u205))
(define-constant err-unauthorized (err u206))
(define-constant err-already-decided (err u207))
(define-constant err-invalid-status (err u208))

;; Alternative types
(define-constant type-document u1)
(define-constant type-video u2)
(define-constant type-poll u3)

;; Status types
(define-constant status-active u0)
(define-constant status-completed u1)
(define-constant status-expired u2)

;; Maximum decision window (blocks - ~24 hours at 10 min blocks)
(define-constant max-decision-window u144)

;; Data vars
(define-data-var alternative-counter uint u0)
(define-data-var total-conversions uint u0)
(define-data-var total-completed uint u0)
(define-data-var total-expired uint u0)

;; Async alternative structure
(define-map async-alternatives
  uint
  {
    meeting-id: uint,
    alt-type: uint,
    title: (string-utf8 200),
    description: (string-utf8 1000),
    creator: principal,
    status: uint,
    created-at: uint,
    decision-deadline: uint,
    completed-at: uint,
    participant-count: uint
  }
)

;; Document templates
(define-map document-templates
  uint
  {
    alternative-id: uint,
    template-type: (string-ascii 50),
    sections: (list 10 (string-ascii 100)),
    created-at: uint
  }
)

;; Video prompts for Loom
(define-map video-prompts
  uint
  {
    alternative-id: uint,
    prompt-text: (string-utf8 500),
    max-duration: uint,
    key-points: (list 5 (string-utf8 100)),
    created-at: uint
  }
)

;; Decision tracking
(define-map decisions
  { alternative-id: uint, participant: principal }
  {
    decision: (string-ascii 20),
    comment: (string-utf8 300),
    decided-at: uint
  }
)

;; User conversion statistics
(define-map user-conversion-stats
  principal
  {
    total-created: uint,
    documents-created: uint,
    videos-created: uint,
    polls-created: uint,
    completed-count: uint
  }
)

;; Read-only functions

(define-read-only (get-alternative (alternative-id uint))
  (map-get? async-alternatives alternative-id)
)

(define-read-only (get-alternative-counter)
  (var-get alternative-counter)
)

(define-read-only (get-total-conversions)
  (var-get total-conversions)
)

(define-read-only (get-total-completed)
  (var-get total-completed)
)

(define-read-only (get-total-expired)
  (var-get total-expired)
)

(define-read-only (get-document-template (alternative-id uint))
  (map-get? document-templates alternative-id)
)

(define-read-only (get-video-prompt (alternative-id uint))
  (map-get? video-prompts alternative-id)
)

(define-read-only (get-decision (alternative-id uint) (participant principal))
  (map-get? decisions { alternative-id: alternative-id, participant: participant })
)

(define-read-only (get-user-conversion-stats (user principal))
  (default-to
    { total-created: u0, documents-created: u0, videos-created: u0, polls-created: u0, completed-count: u0 }
    (map-get? user-conversion-stats user)
  )
)

(define-read-only (is-deadline-passed (alternative-id uint))
  (match (get-alternative alternative-id)
    alternative (> stacks-block-height (get decision-deadline alternative))
    false
  )
)

(define-read-only (has-decided (alternative-id uint) (participant principal))
  (is-some (get-decision alternative-id participant))
)

;; Private functions

(define-private (increment-conversion-stat (user principal) (stat-type (string-ascii 20)))
  (let ((current-stats (get-user-conversion-stats user)))
    (if (is-eq stat-type "document")
      (map-set user-conversion-stats user 
        (merge current-stats { 
          total-created: (+ (get total-created current-stats) u1),
          documents-created: (+ (get documents-created current-stats) u1)
        })
      )
      (if (is-eq stat-type "video")
        (map-set user-conversion-stats user
          (merge current-stats {
            total-created: (+ (get total-created current-stats) u1),
            videos-created: (+ (get videos-created current-stats) u1)
          })
        )
        (if (is-eq stat-type "poll")
          (map-set user-conversion-stats user
            (merge current-stats {
              total-created: (+ (get total-created current-stats) u1),
              polls-created: (+ (get polls-created current-stats) u1)
            })
          )
          (if (is-eq stat-type "completed")
            (map-set user-conversion-stats user
              (merge current-stats { completed-count: (+ (get completed-count current-stats) u1) })
            )
            true
          )
        )
      )
    )
  )
)

;; Public functions

(define-public (create-async-alternative
  (meeting-id uint)
  (alt-type uint)
  (title (string-utf8 200))
  (description (string-utf8 1000))
  (decision-blocks uint))
  (let
    (
      (alternative-id (+ (var-get alternative-counter) u1))
      (current-block stacks-block-height)
      (deadline (+ current-block decision-blocks))
    )
    ;; Validate alternative type
    (asserts! 
      (or (is-eq alt-type type-document) 
          (or (is-eq alt-type type-video) (is-eq alt-type type-poll)))
      err-invalid-type
    )
    
    ;; Validate decision window
    (asserts! (<= decision-blocks max-decision-window) err-invalid-deadline)
    (asserts! (> decision-blocks u0) err-invalid-deadline)
    
    ;; Create async alternative
    (map-set async-alternatives alternative-id {
      meeting-id: meeting-id,
      alt-type: alt-type,
      title: title,
      description: description,
      creator: tx-sender,
      status: status-active,
      created-at: current-block,
      decision-deadline: deadline,
      completed-at: u0,
      participant-count: u0
    })
    
    ;; Update counters
    (var-set alternative-counter alternative-id)
    (var-set total-conversions (+ (var-get total-conversions) u1))
    
    ;; Update user stats based on type
    (if (is-eq alt-type type-document)
      (increment-conversion-stat tx-sender "document")
      (if (is-eq alt-type type-video)
        (increment-conversion-stat tx-sender "video")
        (increment-conversion-stat tx-sender "poll")
      )
    )
    
    (ok alternative-id)
  )
)

(define-public (create-document-template
  (alternative-id uint)
  (template-type (string-ascii 50))
  (sections (list 10 (string-ascii 100))))
  (let
    (
      (alternative (unwrap! (get-alternative alternative-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Only creator can create template
    (asserts! (is-eq tx-sender (get creator alternative)) err-unauthorized)
    
    ;; Ensure it's a document type
    (asserts! (is-eq (get alt-type alternative) type-document) err-invalid-type)
    
    ;; Create document template
    (map-set document-templates alternative-id {
      alternative-id: alternative-id,
      template-type: template-type,
      sections: sections,
      created-at: current-block
    })
    
    (ok true)
  )
)

(define-public (create-video-prompt
  (alternative-id uint)
  (prompt-text (string-utf8 500))
  (max-duration uint)
  (key-points (list 5 (string-utf8 100))))
  (let
    (
      (alternative (unwrap! (get-alternative alternative-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Only creator can create prompt
    (asserts! (is-eq tx-sender (get creator alternative)) err-unauthorized)
    
    ;; Ensure it's a video type
    (asserts! (is-eq (get alt-type alternative) type-video) err-invalid-type)
    
    ;; Create video prompt
    (map-set video-prompts alternative-id {
      alternative-id: alternative-id,
      prompt-text: prompt-text,
      max-duration: max-duration,
      key-points: key-points,
      created-at: current-block
    })
    
    (ok true)
  )
)

(define-public (submit-decision
  (alternative-id uint)
  (decision (string-ascii 20))
  (comment (string-utf8 300)))
  (let
    (
      (alternative (unwrap! (get-alternative alternative-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Check alternative is still active
    (asserts! (is-eq (get status alternative) status-active) err-invalid-status)
    
    ;; Check deadline hasn't passed
    (asserts! (<= current-block (get decision-deadline alternative)) err-deadline-passed)
    
    ;; Check user hasn't already decided
    (asserts! (not (has-decided alternative-id tx-sender)) err-already-decided)
    
    ;; Record decision
    (map-set decisions
      { alternative-id: alternative-id, participant: tx-sender }
      {
        decision: decision,
        comment: comment,
        decided-at: current-block
      }
    )
    
    ;; Update participant count
    (map-set async-alternatives alternative-id
      (merge alternative {
        participant-count: (+ (get participant-count alternative) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (complete-alternative (alternative-id uint))
  (let
    (
      (alternative (unwrap! (get-alternative alternative-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Only creator can complete
    (asserts! (is-eq tx-sender (get creator alternative)) err-unauthorized)
    
    ;; Check alternative is active
    (asserts! (is-eq (get status alternative) status-active) err-invalid-status)
    
    ;; Update status
    (map-set async-alternatives alternative-id
      (merge alternative {
        status: status-completed,
        completed-at: current-block
      })
    )
    
    ;; Update counters
    (var-set total-completed (+ (var-get total-completed) u1))
    
    ;; Update user stats
    (increment-conversion-stat tx-sender "completed")
    
    (ok true)
  )
)

(define-public (expire-alternative (alternative-id uint))
  (let
    (
      (alternative (unwrap! (get-alternative alternative-id) err-not-found))
      (current-block stacks-block-height)
    )
    ;; Check alternative is active
    (asserts! (is-eq (get status alternative) status-active) err-invalid-status)
    
    ;; Check deadline has passed
    (asserts! (> current-block (get decision-deadline alternative)) err-invalid-deadline)
    
    ;; Update status
    (map-set async-alternatives alternative-id
      (merge alternative {
        status: status-expired,
        completed-at: current-block
      })
    )
    
    ;; Update counters
    (var-set total-expired (+ (var-get total-expired) u1))
    
    (ok true)
  )
)

