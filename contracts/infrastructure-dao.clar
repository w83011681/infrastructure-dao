;; Infrastructure DAO - Community Infrastructure Funding Platform
;; This contract manages decentralized infrastructure project proposals, voting, funding, and milestone-based releases

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-voting-closed (err u105))
(define-constant err-voting-active (err u106))
(define-constant err-insufficient-funds (err u107))
(define-constant err-already-voted (err u108))
(define-constant err-invalid-amount (err u109))
(define-constant err-milestone-incomplete (err u110))
(define-constant err-milestone-complete (err u111))
(define-constant err-not-approved (err u112))
(define-constant err-invalid-proposal (err u113))

;; Proposal status constants
(define-constant status-proposed u1)
(define-constant status-active u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)
(define-constant status-rejected u5)

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var milestone-counter uint u0)
(define-data-var voting-period uint u1440) ;; blocks (~10 days)
(define-data-var quorum-threshold uint u30) ;; 30% participation required
(define-data-var proposal-stake uint u1000000000) ;; 1000 STX minimum stake
(define-data-var contract-initialized bool false)

;; Data Maps
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    voting-deadline: uint,
    yes-votes: uint,
    no-votes: uint,
    status: uint,
    stake-amount: uint,
    created-at: uint
  }
)

(define-map projects
  uint
  {
    total-funded: uint,
    milestone-count: uint,
    completed-milestones: uint,
    project-status: uint,
    funds-available: uint
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, weight: uint }
)

(define-map contributions
  { project-id: uint, contributor: principal }
  { amount: uint, withdrawn: bool }
)

(define-map total-contributions
  uint
  uint
)

(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    description: (string-ascii 200),
    funding-allocated: uint,
    completed: bool,
    funds-released: bool
  }
)

(define-map project-milestones
  uint
  (list 20 uint)
)

;; Private Functions
(define-private (calculate-vote-weight (amount uint))
  (/ amount u1000000)
)

;; Read-Only Functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-project-info (project-id uint))
  (map-get? projects project-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-contribution (project-id uint) (contributor principal))
  (map-get? contributions { project-id: project-id, contributor: contributor })
)

(define-read-only (get-total-contributions (project-id uint))
  (default-to u0 (map-get? total-contributions project-id))
)

(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (map-get? milestones { project-id: project-id, milestone-id: milestone-id })
)

(define-read-only (get-voting-parameters)
  {
    voting-period: (var-get voting-period),
    quorum-threshold: (var-get quorum-threshold),
    proposal-stake: (var-get proposal-stake)
  }
)

(define-read-only (get-proposal-count)
  (var-get proposal-counter)
)

(define-read-only (get-contract-balance)
  (stx-get-balance (as-contract tx-sender))
)

;; Public Functions - Administrative
(define-public (initialize (initial-voting-period uint) (initial-quorum uint) (initial-stake uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (var-get contract-initialized)) err-already-exists)
    (var-set voting-period initial-voting-period)
    (var-set quorum-threshold initial-quorum)
    (var-set proposal-stake initial-stake)
    (var-set contract-initialized true)
    (ok true)
  )
)

(define-public (update-voting-parameters (new-voting-period uint) (new-quorum uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-voting-period u0) err-invalid-amount)
    (asserts! (<= new-quorum u100) err-invalid-amount)
    (var-set voting-period new-voting-period)
    (var-set quorum-threshold new-quorum)
    (ok true)
  )
)

(define-public (update-proposal-stake (new-stake uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-stake u0) err-invalid-amount)
    (var-set proposal-stake new-stake)
    (ok true)
  )
)

;; Public Functions - Proposals
(define-public (submit-proposal (title (string-ascii 100)) (description (string-ascii 500)) (funding-goal uint))
  (let
    (
      (proposal-id (+ (var-get proposal-counter) u1))
      (stake (var-get proposal-stake))
      (deadline (+ stacks-block-height (var-get voting-period)))
    )
    (asserts! (> funding-goal u0) err-invalid-amount)
    (try! (stx-transfer? stake tx-sender (as-contract tx-sender)))
    (map-set proposals proposal-id
      {
        proposer: tx-sender,
        title: title,
        description: description,
        funding-goal: funding-goal,
        voting-deadline: deadline,
        yes-votes: u0,
        no-votes: u0,
        status: status-proposed,
        stake-amount: stake,
        created-at: stacks-block-height
      }
    )
    (map-set projects proposal-id
      {
        total-funded: u0,
        milestone-count: u0,
        completed-milestones: u0,
        project-status: status-proposed,
        funds-available: u0
      }
    )
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (voter-balance (stx-get-balance tx-sender))
      (vote-power (calculate-vote-weight voter-balance))
    )
    (asserts! (< stacks-block-height (get voting-deadline proposal)) err-voting-closed)
    (asserts! (is-eq (get status proposal) status-proposed) err-invalid-status)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: tx-sender })) err-already-voted)
    (asserts! (> vote-power u0) err-invalid-amount)
    
    (map-set votes 
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote-for, weight: vote-power }
    )
    
    (map-set proposals proposal-id
      (merge proposal
        {
          yes-votes: (if vote-for (+ (get yes-votes proposal) vote-power) (get yes-votes proposal)),
          no-votes: (if vote-for (get no-votes proposal) (+ (get no-votes proposal) vote-power))
        }
      )
    )
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
      (approval-rate (if (> total-votes u0) (/ (* (get yes-votes proposal) u100) total-votes) u0))
      (passed (and (>= approval-rate (var-get quorum-threshold)) (> (get yes-votes proposal) (get no-votes proposal))))
    )
    (asserts! (>= stacks-block-height (get voting-deadline proposal)) err-voting-active)
    (asserts! (is-eq (get status proposal) status-proposed) err-invalid-status)
    
    (if passed
      (begin
        (map-set proposals proposal-id (merge proposal { status: status-active }))
        (map-set projects proposal-id
          (merge (unwrap! (map-get? projects proposal-id) err-not-found)
            { project-status: status-active }
          )
        )
        (try! (as-contract (stx-transfer? (get stake-amount proposal) tx-sender (get proposer proposal))))
        (ok true)
      )
      (begin
        (map-set proposals proposal-id (merge proposal { status: status-rejected }))
        (map-set projects proposal-id
          (merge (unwrap! (map-get? projects proposal-id) err-not-found)
            { project-status: status-rejected }
          )
        )
        (try! (as-contract (stx-transfer? (get stake-amount proposal) tx-sender (get proposer proposal))))
        (ok false)
      )
    )
  )
)

(define-public (cancel-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
    (asserts! (is-eq (get status proposal) status-proposed) err-invalid-status)
    (asserts! (< stacks-block-height (get voting-deadline proposal)) err-voting-closed)
    
    (map-set proposals proposal-id (merge proposal { status: status-cancelled }))
    (map-set projects proposal-id
      (merge (unwrap! (map-get? projects proposal-id) err-not-found)
        { project-status: status-cancelled }
      )
    )
    (try! (as-contract (stx-transfer? (get stake-amount proposal) tx-sender (get proposer proposal))))
    (ok true)
  )
)

;; Public Functions - Funding
(define-public (contribute-to-project (project-id uint) (amount uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals project-id) err-not-found))
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (current-contribution (default-to { amount: u0, withdrawn: false }
        (map-get? contributions { project-id: project-id, contributor: tx-sender })))
      (new-total (+ (get amount current-contribution) amount))
      (project-total (+ (get total-funded project) amount))
    )
    (asserts! (is-eq (get status proposal) status-active) err-invalid-status)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= project-total (get funding-goal proposal)) err-invalid-amount)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set contributions
      { project-id: project-id, contributor: tx-sender }
      { amount: new-total, withdrawn: false }
    )
    
    (map-set total-contributions project-id project-total)
    
    (map-set projects project-id
      (merge project
        {
          total-funded: project-total,
          funds-available: (+ (get funds-available project) amount)
        }
      )
    )
    (ok true)
  )
)

(define-public (add-milestone (project-id uint) (description (string-ascii 200)) (funding-allocated uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals project-id) err-not-found))
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (milestone-id (+ (get milestone-count project) u1))
    )
    (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
    (asserts! (is-eq (get status proposal) status-active) err-invalid-status)
    (asserts! (> funding-allocated u0) err-invalid-amount)
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      {
        description: description,
        funding-allocated: funding-allocated,
        completed: false,
        funds-released: false
      }
    )
    
    (map-set projects project-id
      (merge project { milestone-count: milestone-id })
    )
    (ok milestone-id)
  )
)

(define-public (complete-milestone (project-id uint) (milestone-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals project-id) err-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
    (asserts! (not (get completed milestone)) err-milestone-complete)
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone { completed: true })
    )
    (ok true)
  )
)

(define-public (release-milestone-funds (project-id uint) (milestone-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals project-id) err-not-found))
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
      (amount (get funding-allocated milestone))
    )
    (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
    (asserts! (get completed milestone) err-milestone-incomplete)
    (asserts! (not (get funds-released milestone)) err-milestone-complete)
    (asserts! (>= (get funds-available project) amount) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? amount tx-sender (get proposer proposal))))
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone { funds-released: true })
    )
    
    (map-set projects project-id
      (merge project
        {
          completed-milestones: (+ (get completed-milestones project) u1),
          funds-available: (- (get funds-available project) amount)
        }
      )
    )
    
    (if (is-eq (get completed-milestones (merge project { completed-milestones: (+ (get completed-milestones project) u1) }))
               (get milestone-count project))
      (begin
        (map-set proposals project-id (merge proposal { status: status-completed }))
        (map-set projects project-id
          (merge (merge project
            {
              completed-milestones: (+ (get completed-milestones project) u1),
              funds-available: (- (get funds-available project) amount)
            })
            { project-status: status-completed }
          )
        )
        (ok true)
      )
      (ok true)
    )
  )
)

(define-public (withdraw-contribution (project-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals project-id) err-not-found))
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (contribution (unwrap! (map-get? contributions { project-id: project-id, contributor: tx-sender }) err-not-found))
      (amount (get amount contribution))
    )
    (asserts! (or (is-eq (get status proposal) status-rejected)
                  (is-eq (get status proposal) status-cancelled)) err-invalid-status)
    (asserts! (not (get withdrawn contribution)) err-invalid-status)
    (asserts! (> amount u0) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    
    (map-set contributions
      { project-id: project-id, contributor: tx-sender }
      (merge contribution { withdrawn: true })
    )
    (ok amount)
  )
)

;; title: infrastructure-dao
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

