;; Infrastructure DAO - Crypto-Backed Local Infrastructure Funding
;; A decentralized system for communities to crowdfund infrastructure projects

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-already-voted (err u104))
(define-constant err-voting-closed (err u105))
(define-constant err-insufficient-funds (err u106))
(define-constant err-project-not-active (err u107))
(define-constant err-invalid-status (err u108))
(define-constant err-milestone-not-found (err u109))
(define-constant err-already-completed (err u110))
(define-constant err-voting-still-open (err u111))
(define-constant err-insufficient-votes (err u112))
(define-constant err-cannot-cancel (err u113))
(define-constant err-already-claimed (err u114))
(define-constant err-nothing-to-claim (err u115))

;; Minimum proposal deposit (10 STX)
(define-constant min-proposal-deposit u10000000)

;; Voting threshold (60% approval required)
(define-constant approval-threshold u60)

;; Voting period in blocks (approximately 2 weeks)
(define-constant voting-period u2016)

;; Data Variables
(define-data-var project-nonce uint u0)
(define-data-var milestone-nonce uint u0)
(define-data-var total-treasury-balance uint u0)
(define-data-var contract-paused bool false)

;; Project status types
(define-constant status-proposed u1)
(define-constant status-active u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Maps

;; Project data structure
(define-map projects
  { project-id: uint }
  {
    owner: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    location: (string-ascii 100),
    funding-goal: uint,
    total-funded: uint,
    status: uint,
    created-at: uint,
    voting-ends-at: uint,
    votes-for: uint,
    votes-against: uint,
    total-votes: uint,
    milestones-count: uint,
    completed-milestones: uint
  }
)

;; Individual contributions tracking
(define-map contributions
  { project-id: uint, contributor: principal }
  { amount: uint, contributed-at: uint, claimed-refund: bool }
)

;; Vote tracking to prevent double voting
(define-map proposal-votes
  { project-id: uint, voter: principal }
  { vote: bool, weight: uint }
)

;; Milestone data structure
(define-map milestones
  { milestone-id: uint }
  {
    project-id: uint,
    title: (string-ascii 100),
    description: (string-ascii 300),
    funding-amount: uint,
    completed: bool,
    votes-for: uint,
    votes-against: uint,
    voting-ends-at: uint,
    evidence-hash: (optional (string-ascii 64))
  }
)

;; Milestone vote tracking
(define-map milestone-votes
  { milestone-id: uint, voter: principal }
  { vote: bool, weight: uint }
)

;; Contributor voting power based on total contributions
(define-map voter-power
  { voter: principal }
  { total-contributed: uint }
)

;; Project milestone mapping
(define-map project-milestones
  { project-id: uint, milestone-index: uint }
  { milestone-id: uint }
)

;; Treasury allocation per project
(define-map project-treasury
  { project-id: uint }
  { allocated: uint, disbursed: uint }
)

;; Read-only functions

;; Get project details
(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

;; Get contribution details
(define-read-only (get-contribution (project-id uint) (contributor principal))
  (map-get? contributions { project-id: project-id, contributor: contributor })
)

;; Get milestone details
(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id })
)

;; Get total treasury balance
(define-read-only (get-treasury-balance)
  (ok (var-get total-treasury-balance))
)

;; Get project treasury allocation
(define-read-only (get-project-allocation (project-id uint))
  (map-get? project-treasury { project-id: project-id })
)

;; Get voter power
(define-read-only (get-voter-power (voter principal))
  (default-to { total-contributed: u0 }
    (map-get? voter-power { voter: voter }))
)

;; Check if user has voted on proposal
(define-read-only (has-voted-on-proposal (project-id uint) (voter principal))
  (is-some (map-get? proposal-votes { project-id: project-id, voter: voter }))
)

;; Check if user has voted on milestone
(define-read-only (has-voted-on-milestone (milestone-id uint) (voter principal))
  (is-some (map-get? milestone-votes { milestone-id: milestone-id, voter: voter }))
)

;; Get current project nonce
(define-read-only (get-project-nonce)
  (ok (var-get project-nonce))
)

;; Calculate voting result
(define-read-only (calculate-vote-result (votes-for uint) (votes-against uint))
  (let
    (
      (total-votes (+ votes-for votes-against))
    )
    (if (is-eq total-votes u0)
      (ok false)
      (ok (>= (* votes-for u100) (* total-votes approval-threshold)))
    )
  )
)

;; Public functions

;; Submit a new infrastructure project proposal
(define-public (submit-proposal 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (location (string-ascii 100))
    (funding-goal uint))
  (let
    (
      (project-id (+ (var-get project-nonce) u1))
      (voting-ends (+ stacks-block-height voting-period))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (>= funding-goal min-proposal-deposit) err-invalid-amount)
    
    ;; Store project data
    (map-set projects
      { project-id: project-id }
      {
        owner: tx-sender,
        title: title,
        description: description,
        location: location,
        funding-goal: funding-goal,
        total-funded: u0,
        status: status-proposed,
        created-at: stacks-block-height,
        voting-ends-at: voting-ends,
        votes-for: u0,
        votes-against: u0,
        total-votes: u0,
        milestones-count: u0,
        completed-milestones: u0
      }
    )
    
    ;; Initialize project treasury
    (map-set project-treasury
      { project-id: project-id }
      { allocated: u0, disbursed: u0 }
    )
    
    ;; Increment nonce
    (var-set project-nonce project-id)
    
    (ok project-id)
  )
)

;; Vote on a project proposal
(define-public (vote-on-proposal (project-id uint) (vote-for bool))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (voter-info (get-voter-power tx-sender))
      (vote-weight (if (> (get total-contributed voter-info) u0) (get total-contributed voter-info) u1))
    )
    (asserts! (is-eq (get status project) status-proposed) err-invalid-status)
    (asserts! (not (>= stacks-block-height (get voting-ends-at project))) err-voting-closed)
    (asserts! (not (has-voted-on-proposal project-id tx-sender)) err-already-voted)
    
    ;; Record vote
    (map-set proposal-votes
      { project-id: project-id, voter: tx-sender }
      { vote: vote-for, weight: vote-weight }
    )
    
    ;; Update project vote counts
    (map-set projects
      { project-id: project-id }
      (merge project {
        votes-for: (if vote-for (+ (get votes-for project) vote-weight) (get votes-for project)),
        votes-against: (if vote-for (get votes-against project) (+ (get votes-against project) vote-weight)),
        total-votes: (+ (get total-votes project) vote-weight)
      })
    )
    
    (ok true)
  )
)

;; Finalize proposal voting and activate if approved
(define-public (finalize-proposal (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (vote-result (unwrap! (calculate-vote-result 
        (get votes-for project) 
        (get votes-against project)) err-invalid-status))
    )
    (asserts! (is-eq (get status project) status-proposed) err-invalid-status)
    (asserts! (>= stacks-block-height (get voting-ends-at project)) err-voting-still-open)
    
    ;; Update project status based on vote result
    (if vote-result
      (begin
        (map-set projects
          { project-id: project-id }
          (merge project { status: status-active })
        )
        (ok { approved: true, status: status-active })
      )
      (begin
        (map-set projects
          { project-id: project-id }
          (merge project { status: status-cancelled })
        )
        (ok { approved: false, status: status-cancelled })
      )
    )
  )
)

;; Contribute funds to an active project
(define-public (contribute-to-project (project-id uint) (amount uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (existing-contribution (default-to 
        { amount: u0, contributed-at: u0, claimed-refund: false }
        (map-get? contributions { project-id: project-id, contributor: tx-sender })))
      (new-total (+ (get amount existing-contribution) amount))
      (voter-info (get-voter-power tx-sender))
    )
    (asserts! (is-eq (get status project) status-active) err-project-not-active)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update contribution record
    (map-set contributions
      { project-id: project-id, contributor: tx-sender }
      { 
        amount: new-total, 
        contributed-at: stacks-block-height,
        claimed-refund: false
      }
    )
    
    ;; Update project total funded
    (map-set projects
      { project-id: project-id }
      (merge project { 
        total-funded: (+ (get total-funded project) amount)
      })
    )
    
    ;; Update voter power
    (map-set voter-power
      { voter: tx-sender }
      { total-contributed: (+ (get total-contributed voter-info) amount) }
    )
    
    ;; Update treasury
    (let
      (
        (treasury (unwrap! (map-get? project-treasury { project-id: project-id }) err-not-found))
      )
      (map-set project-treasury
        { project-id: project-id }
        { 
          allocated: (+ (get allocated treasury) amount),
          disbursed: (get disbursed treasury)
        }
      )
    )
    
    (var-set total-treasury-balance (+ (var-get total-treasury-balance) amount))
    
    (ok { contributed: amount, total: new-total })
  )
)

;; Create a milestone for a project
(define-public (create-milestone
    (project-id uint)
    (title (string-ascii 100))
    (description (string-ascii 300))
    (funding-amount uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (milestone-id (+ (var-get milestone-nonce) u1))
      (milestone-index (get milestones-count project))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (is-eq (get status project) status-active) err-project-not-active)
    (asserts! (> funding-amount u0) err-invalid-amount)
    
    ;; Create milestone
    (map-set milestones
      { milestone-id: milestone-id }
      {
        project-id: project-id,
        title: title,
        description: description,
        funding-amount: funding-amount,
        completed: false,
        votes-for: u0,
        votes-against: u0,
        voting-ends-at: u0,
        evidence-hash: none
      }
    )
    
    ;; Link milestone to project
    (map-set project-milestones
      { project-id: project-id, milestone-index: milestone-index }
      { milestone-id: milestone-id }
    )
    
    ;; Update project milestone count
    (map-set projects
      { project-id: project-id }
      (merge project { 
        milestones-count: (+ (get milestones-count project) u1)
      })
    )
    
    ;; Increment milestone nonce
    (var-set milestone-nonce milestone-id)
    
    (ok milestone-id)
  )
)

;; Submit evidence for milestone completion
(define-public (submit-milestone-evidence 
    (milestone-id uint)
    (evidence-hash (string-ascii 64)))
  (let
    (
      (milestone (unwrap! (map-get? milestones { milestone-id: milestone-id }) err-milestone-not-found))
      (project (unwrap! (map-get? projects { project-id: (get project-id milestone) }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (not (get completed milestone)) err-already-completed)
    
    ;; Update milestone with evidence and start voting
    (map-set milestones
      { milestone-id: milestone-id }
      (merge milestone {
        evidence-hash: (some evidence-hash),
        voting-ends-at: (+ stacks-block-height voting-period)
      })
    )
    
    (ok true)
  )
)

;; Vote on milestone completion
(define-public (vote-on-milestone (milestone-id uint) (vote-for bool))
  (let
    (
      (milestone (unwrap! (map-get? milestones { milestone-id: milestone-id }) err-milestone-not-found))
      (voter-info (get-voter-power tx-sender))
      (vote-weight (if (> (get total-contributed voter-info) u0) (get total-contributed voter-info) u1))
    )
    (asserts! (not (get completed milestone)) err-already-completed)
    (asserts! (is-some (get evidence-hash milestone)) err-invalid-status)
    (asserts! (not (>= stacks-block-height (get voting-ends-at milestone))) err-voting-closed)
    (asserts! (not (has-voted-on-milestone milestone-id tx-sender)) err-already-voted)
    
    ;; Record vote
    (map-set milestone-votes
      { milestone-id: milestone-id, voter: tx-sender }
      { vote: vote-for, weight: vote-weight }
    )
    
    ;; Update milestone vote counts
    (map-set milestones
      { milestone-id: milestone-id }
      (merge milestone {
        votes-for: (if vote-for (+ (get votes-for milestone) vote-weight) (get votes-for milestone)),
        votes-against: (if vote-for (get votes-against milestone) (+ (get votes-against milestone) vote-weight))
      })
    )
    
    (ok true)
  )
)

;; Finalize milestone and release funds
(define-public (finalize-milestone (milestone-id uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones { milestone-id: milestone-id }) err-milestone-not-found))
      (project (unwrap! (map-get? projects { project-id: (get project-id milestone) }) err-not-found))
      (vote-result (unwrap! (calculate-vote-result 
        (get votes-for milestone) 
        (get votes-against milestone)) err-invalid-status))
      (treasury (unwrap! (map-get? project-treasury { project-id: (get project-id milestone) }) err-not-found))
    )
    (asserts! (not (get completed milestone)) err-already-completed)
    (asserts! (>= stacks-block-height (get voting-ends-at milestone)) err-voting-still-open)
    (asserts! vote-result err-insufficient-votes)
    (asserts! (>= (- (get allocated treasury) (get disbursed treasury)) 
                  (get funding-amount milestone)) err-insufficient-funds)
    
    ;; Release funds to project owner
    (try! (as-contract (stx-transfer? 
      (get funding-amount milestone)
      tx-sender
      (get owner project))))
    
    ;; Mark milestone as completed
    (map-set milestones
      { milestone-id: milestone-id }
      (merge milestone { completed: true })
    )
    
    ;; Update treasury
    (map-set project-treasury
      { project-id: (get project-id milestone) }
      { 
        allocated: (get allocated treasury),
        disbursed: (+ (get disbursed treasury) (get funding-amount milestone))
      }
    )
    
    ;; Update project completed milestones
    (map-set projects
      { project-id: (get project-id milestone) }
      (merge project { 
        completed-milestones: (+ (get completed-milestones project) u1)
      })
    )
    
    ;; Update total treasury
    (var-set total-treasury-balance 
      (- (var-get total-treasury-balance) (get funding-amount milestone)))
    
    ;; Check if all milestones completed
    (if (is-eq (+ (get completed-milestones project) u1) (get milestones-count project))
      (map-set projects
        { project-id: (get project-id milestone) }
        (merge project { status: status-completed }))
      true
    )
    
    (ok { released: (get funding-amount milestone) })
  )
)

;; Cancel project and enable refunds
(define-public (cancel-project (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (or (is-eq (get status project) status-proposed)
                  (is-eq (get status project) status-active)) err-cannot-cancel)
    
    ;; Update project status
    (map-set projects
      { project-id: project-id }
      (merge project { status: status-cancelled })
    )
    
    (ok true)
  )
)

;; Claim refund for cancelled project
(define-public (claim-refund (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (contribution (unwrap! (map-get? contributions 
        { project-id: project-id, contributor: tx-sender }) err-not-found))
      (refund-amount (get amount contribution))
    )
    (asserts! (is-eq (get status project) status-cancelled) err-invalid-status)
    (asserts! (not (get claimed-refund contribution)) err-already-claimed)
    (asserts! (> refund-amount u0) err-nothing-to-claim)
    
    ;; Transfer refund to contributor
    (try! (as-contract (stx-transfer? refund-amount tx-sender tx-sender)))
    
    ;; Mark refund as claimed
    (map-set contributions
      { project-id: project-id, contributor: tx-sender }
      (merge contribution { claimed-refund: true })
    )
    
    ;; Update treasury
    (let
      (
        (treasury (unwrap! (map-get? project-treasury { project-id: project-id }) err-not-found))
      )
      (map-set project-treasury
        { project-id: project-id }
        { 
          allocated: (- (get allocated treasury) refund-amount),
          disbursed: (get disbursed treasury)
        }
      )
    )
    
    (var-set total-treasury-balance (- (var-get total-treasury-balance) refund-amount))
    
    (ok refund-amount)
  )
)

;; Emergency pause function (contract owner only)
(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

