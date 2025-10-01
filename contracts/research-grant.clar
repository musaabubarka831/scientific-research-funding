;; research-grant
;; Scientific Research Funding Platform Smart Contract
;; Submit research proposals, facilitate community voting on funding, 
;; release grants based on milestone completion, manage peer review processes, 
;; and track research impact metrics

;; constants
(define-constant contract-owner tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-UNAUTHORIZED (err u102))
(define-constant ERR-ALREADY-VOTED (err u103))
(define-constant ERR-INSUFFICIENT-FUNDS (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-MILESTONE-NOT-READY (err u106))
(define-constant ERR-ALREADY-REVIEWED (err u107))

;; Proposal status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-UNDER-REVIEW u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-ACTIVE u4)
(define-constant STATUS-COMPLETED u5)

;; Funding percentages
(define-constant INITIAL-FUNDING-PERCENT u30)
(define-constant MILESTONE-FUNDING-PERCENT u60)
(define-constant FINAL-FUNDING-PERCENT u10)

;; data vars
(define-data-var next-proposal-id uint u1)
(define-data-var next-review-id uint u1)
(define-data-var total-funding-pool uint u0)
(define-data-var min-reviewers uint u3)
(define-data-var voting-period uint u1440) ;; blocks (approximately 10 days)

;; data maps
;; Research proposals storage
(define-map research-proposals uint {
    researcher: principal,
    title: (string-utf8 200),
    description: (string-utf8 1000),
    funding-amount: uint,
    status: uint,
    created-at: uint,
    voting-ends-at: uint,
    yes-votes: uint,
    no-votes: uint,
    total-reviewers: uint,
    approved-reviewers: uint,
    milestones-completed: uint,
    total-milestones: uint,
    impact-score: uint
})

;; Researcher profiles and reputation
(define-map researcher-profiles principal {
    name: (string-utf8 100),
    institution: (string-utf8 200),
    reputation-score: uint,
    proposals-submitted: uint,
    proposals-completed: uint,
    total-funding-received: uint
})

;; Peer reviews for proposals
(define-map peer-reviews uint {
    proposal-id: uint,
    reviewer: principal,
    rating: uint, ;; 1-10 scale
    comments: (string-utf8 500),
    reviewed-at: uint,
    expertise-match: uint ;; 1-5 scale
})

;; Community votes on proposals
(define-map proposal-votes {proposal-id: uint, voter: principal} {
    vote: bool, ;; true for yes, false for no
    voting-power: uint,
    voted-at: uint
})

;; Milestone tracking for active research
(define-map research-milestones {proposal-id: uint, milestone-id: uint} {
    description: (string-utf8 300),
    funding-percentage: uint,
    completed: bool,
    completion-date: uint,
    verification-hash: (optional (buff 32))
})

;; Funding disbursements tracking
(define-map funding-disbursements uint {
    researcher: principal,
    amount: uint,
    disbursed-at: uint,
    milestone-id: uint,
    purpose: (string-utf8 200)
})

;; Reviewer qualifications and status
(define-map reviewer-status principal {
    qualified: bool,
    expertise-areas: (list 5 (string-utf8 50)),
    reviews-completed: uint,
    average-rating-given: uint,
    reputation-score: uint
})

;; public functions

;; Submit a new research proposal
(define-public (submit-proposal 
    (title (string-utf8 200))
    (description (string-utf8 1000))
    (funding-amount uint)
    (total-milestones uint))
    (let (
        (proposal-id (var-get next-proposal-id))
        (current-block-height stacks-block-height)
    )
        ;; Create the proposal
        (map-set research-proposals proposal-id {
            researcher: tx-sender,
            title: title,
            description: description,
            funding-amount: funding-amount,
            status: STATUS-PENDING,
            created-at: current-block-height,
            voting-ends-at: (+ current-block-height (var-get voting-period)),
            yes-votes: u0,
            no-votes: u0,
            total-reviewers: u0,
            approved-reviewers: u0,
            milestones-completed: u0,
            total-milestones: total-milestones,
            impact-score: u0
        })
        
        ;; Update researcher profile
        (update-researcher-profile tx-sender)
        
        ;; Increment proposal counter
        (var-set next-proposal-id (+ proposal-id u1))
        
        (ok proposal-id)
    )
)

;; Submit peer review for a proposal
(define-public (submit-peer-review 
    (proposal-id uint)
    (rating uint)
    (comments (string-utf8 500))
    (expertise-match uint))
    (let (
        (review-id (var-get next-review-id))
        (proposal (unwrap! (map-get? research-proposals proposal-id) ERR-NOT-FOUND))
    )
        ;; Verify reviewer is qualified
        (asserts! (default-to false (get qualified (map-get? reviewer-status tx-sender))) ERR-UNAUTHORIZED)
        
        ;; Check if already reviewed this proposal
        (asserts! (is-none (map-get? peer-reviews review-id)) ERR-ALREADY-REVIEWED)
        
        ;; Validate rating
        (asserts! (and (>= rating u1) (<= rating u10)) ERR-UNAUTHORIZED)
        
        ;; Create the review
        (map-set peer-reviews review-id {
            proposal-id: proposal-id,
            reviewer: tx-sender,
            rating: rating,
            comments: comments,
            reviewed-at: stacks-block-height,
            expertise-match: expertise-match
        })
        
        ;; Update proposal review count
        (map-set research-proposals proposal-id 
            (merge proposal {
                total-reviewers: (+ (get total-reviewers proposal) u1),
                approved-reviewers: (if (>= rating u7) 
                                      (+ (get approved-reviewers proposal) u1)
                                      (get approved-reviewers proposal))
            })
        )
        
        ;; Update review counter
        (var-set next-review-id (+ review-id u1))
        
        (ok review-id)
    )
)

;; Community vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool) (voting-power uint))
    (let (
        (proposal (unwrap! (map-get? research-proposals proposal-id) ERR-NOT-FOUND))
        (voter-key {proposal-id: proposal-id, voter: tx-sender})
    )
        ;; Check if already voted
        (asserts! (is-none (map-get? proposal-votes voter-key)) ERR-ALREADY-VOTED)
        
        ;; Check voting period is active
        (asserts! (< stacks-block-height (get voting-ends-at proposal)) ERR-INVALID-STATUS)
        
        ;; Record the vote
        (map-set proposal-votes voter-key {
            vote: vote,
            voting-power: voting-power,
            voted-at: stacks-block-height
        })
        
        ;; Update proposal vote counts
        (map-set research-proposals proposal-id 
            (merge proposal {
                yes-votes: (if vote (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
                no-votes: (if vote (get no-votes proposal) (+ (get no-votes proposal) voting-power))
            })
        )
        
        (ok true)
    )
)

;; Approve proposal after successful review and voting
(define-public (approve-proposal (proposal-id uint))
    (let (
        (proposal (unwrap! (map-get? research-proposals proposal-id) ERR-NOT-FOUND))
    )
        ;; Only contract owner can approve (in a real system, this would be governance)
        (asserts! (is-eq tx-sender contract-owner) ERR-OWNER-ONLY)
        
        ;; Check minimum reviewers requirement
        (asserts! (>= (get total-reviewers proposal) (var-get min-reviewers)) ERR-INVALID-STATUS)
        
        ;; Check if voting period ended and more yes votes
        (asserts! (> (get yes-votes proposal) (get no-votes proposal)) ERR-INVALID-STATUS)
        
        ;; Update proposal status
        (map-set research-proposals proposal-id 
            (merge proposal {status: STATUS-APPROVED})
        )
        
        ;; Disburse initial funding
        (try! (disburse-initial-funding proposal-id))
        
        (ok true)
    )
)

;; Complete milestone and receive funding
(define-public (complete-milestone 
    (proposal-id uint) 
    (milestone-id uint)
    (verification-hash (buff 32)))
    (let (
        (proposal (unwrap! (map-get? research-proposals proposal-id) ERR-NOT-FOUND))
        (milestone-key {proposal-id: proposal-id, milestone-id: milestone-id})
        (milestone (unwrap! (map-get? research-milestones milestone-key) ERR-NOT-FOUND))
    )
        ;; Only the researcher can complete milestones
        (asserts! (is-eq tx-sender (get researcher proposal)) ERR-UNAUTHORIZED)
        
        ;; Check milestone not already completed
        (asserts! (not (get completed milestone)) ERR-INVALID-STATUS)
        
        ;; Mark milestone as completed
        (map-set research-milestones milestone-key 
            (merge milestone {
                completed: true,
                completion-date: stacks-block-height,
                verification-hash: (some verification-hash)
            })
        )
        
        ;; Update proposal milestone count
        (map-set research-proposals proposal-id 
            (merge proposal {
                milestones-completed: (+ (get milestones-completed proposal) u1)
            })
        )
        
        ;; Disburse milestone funding
        (try! (disburse-milestone-funding proposal-id milestone-id))
        
        (ok true)
    )
)

;; read only functions

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
    (map-get? research-proposals proposal-id)
)

;; Get researcher profile
(define-read-only (get-researcher-profile (researcher principal))
    (map-get? researcher-profiles researcher)
)

;; Get review details
(define-read-only (get-review (review-id uint))
    (map-get? peer-reviews review-id)
)

;; Get milestone status
(define-read-only (get-milestone (proposal-id uint) (milestone-id uint))
    (map-get? research-milestones {proposal-id: proposal-id, milestone-id: milestone-id})
)

;; Get funding pool information
(define-read-only (get-funding-pool-info)
    (ok {
        total-pool: (var-get total-funding-pool),
        min-reviewers: (var-get min-reviewers),
        voting-period: (var-get voting-period)
    })
)

;; private functions

;; Update or create researcher profile
(define-private (update-researcher-profile (researcher principal))
    (let (
        (current-profile (default-to 
            {name: u"", institution: u"", reputation-score: u100, 
             proposals-submitted: u0, proposals-completed: u0, total-funding-received: u0}
            (map-get? researcher-profiles researcher)
        ))
    )
        (map-set researcher-profiles researcher 
            (merge current-profile {
                proposals-submitted: (+ (get proposals-submitted current-profile) u1)
            })
        )
    )
)

;; Disburse initial funding (30%)
(define-private (disburse-initial-funding (proposal-id uint))
    (let (
        (proposal (unwrap! (map-get? research-proposals proposal-id) ERR-NOT-FOUND))
        (initial-amount (/ (* (get funding-amount proposal) INITIAL-FUNDING-PERCENT) u100))
    )
        ;; Record disbursement
        (map-set funding-disbursements proposal-id {
            researcher: (get researcher proposal),
            amount: initial-amount,
            disbursed-at: stacks-block-height,
            milestone-id: u0, ;; Initial funding
            purpose: u"Initial research funding"
        })
        
        ;; Update proposal status to active
        (map-set research-proposals proposal-id 
            (merge proposal {status: STATUS-ACTIVE})
        )
        
        (ok initial-amount)
    )
)

;; Disburse milestone funding
(define-private (disburse-milestone-funding (proposal-id uint) (milestone-id uint))
    (let (
        (proposal (unwrap! (map-get? research-proposals proposal-id) ERR-NOT-FOUND))
        (milestone-amount (/ (* (get funding-amount proposal) MILESTONE-FUNDING-PERCENT) 
                            (* (get total-milestones proposal) u100)))
    )
        ;; Record milestone disbursement
        (map-set funding-disbursements 
            (+ (* proposal-id u1000) milestone-id) ;; Unique key for each disbursement
            {
                researcher: (get researcher proposal),
                amount: milestone-amount,
                disbursed-at: stacks-block-height,
                milestone-id: milestone-id,
                purpose: u"Milestone completion funding"
            }
        )
        
        (ok milestone-amount)
    )
)

