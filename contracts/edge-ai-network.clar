;; EdgeAI Network - Blockchain Edge AI Compute Sharing
;; A decentralized platform for sharing computational resources for AI inference

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u1))
(define-constant ERR_NODE_NOT_FOUND (err u2))
(define-constant ERR_JOB_NOT_FOUND (err u3))
(define-constant ERR_INSUFFICIENT_STAKE (err u4))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u5))
(define-constant ERR_INVALID_STATUS (err u6))
(define-constant ERR_JOB_ALREADY_ASSIGNED (err u7))
(define-constant ERR_JOB_NOT_ASSIGNED (err u8))
(define-constant ERR_INVALID_RATING (err u9))
(define-constant ERR_ALREADY_REGISTERED (err u10))
(define-constant ERR_NODE_BUSY (err u11))
(define-constant ERR_JOB_EXPIRED (err u12))

;; Minimum stake required for nodes (1000 STX)
(define-constant MIN_STAKE u1000000000)
;; Platform fee percentage (5%)
(define-constant PLATFORM_FEE_PERCENT u5)
;; Job timeout blocks (1440 blocks = ~1 day)
(define-constant JOB_TIMEOUT_BLOCKS u1440)

;; Data Variables
(define-data-var next-node-id uint u1)
(define-data-var next-job-id uint u1)
(define-data-var total-nodes uint u0)
(define-data-var total-jobs uint u0)
(define-data-var platform-treasury uint u0)

;; Node status types
(define-constant NODE_STATUS_ACTIVE u1)
(define-constant NODE_STATUS_BUSY u2)
(define-constant NODE_STATUS_OFFLINE u3)

;; Job status types
(define-constant JOB_STATUS_PENDING u1)
(define-constant JOB_STATUS_ASSIGNED u2)
(define-constant JOB_STATUS_COMPLETED u3)
(define-constant JOB_STATUS_CANCELLED u4)

;; Data Maps
(define-map nodes
    { node-id: uint }
    {
        owner: principal,
        compute-power: uint,
        memory-gb: uint,
        status: uint,
        stake-amount: uint,
        reputation-score: uint,
        jobs-completed: uint,
        total-earned: uint,
        registered-at: uint
    }
)

(define-map jobs
    { job-id: uint }
    {
        submitter: principal,
        assigned-node: (optional uint),
        compute-required: uint,
        memory-required: uint,
        payment-amount: uint,
        status: uint,
        submitted-at: uint,
        expires-at: uint,
        completed-at: (optional uint),
        result-hash: (optional (buff 32))
    }
)

(define-map node-owners
    { owner: principal }
    { node-id: uint }
)

(define-map job-payments
    { job-id: uint }
    { amount: uint, paid: bool }
)

(define-map node-ratings
    { node-id: uint, rater: principal }
    { rating: uint, job-id: uint }
)

;; Read-only functions
(define-read-only (get-node (node-id uint))
    (map-get? nodes { node-id: node-id })
)

(define-read-only (get-job (job-id uint))
    (map-get? jobs { job-id: job-id })
)

(define-read-only (get-node-by-owner (owner principal))
    (match (map-get? node-owners { owner: owner })
        node-data (get-node (get node-id node-data))
        none
    )
)

(define-read-only (get-network-stats)
    {
        total-nodes: (var-get total-nodes),
        total-jobs: (var-get total-jobs),
        platform-treasury: (var-get platform-treasury)
    }
)

(define-read-only (is-node-available (node-id uint))
    (match (get-node node-id)
        node-data (is-eq (get status node-data) NODE_STATUS_ACTIVE)
        false
    )
)

(define-read-only (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE_PERCENT) u100)
)

;; Private functions
(define-private (calculate-reputation (current-score uint) (rating uint) (jobs-completed uint))
    (let (
        (weight (if (> jobs-completed u0) 
                    (if (> jobs-completed u10) u10 jobs-completed) 
                    u1))
        (weighted-rating (* rating weight))
        (total-weight (+ (* current-score (- jobs-completed u1)) weighted-rating))
    )
        (if (> jobs-completed u0)
            (/ total-weight jobs-completed)
            rating
        )
    )
)

(define-private (is-job-expired (job-id uint))
    (match (get-job job-id)
        job-data (>= burn-block-height (get expires-at job-data))
        true
    )
)

;; Public functions

;; Node Management
(define-public (register-node (compute-power uint) (memory-gb uint) (stake-amount uint))
    (let (
        (node-id (var-get next-node-id))
        (caller tx-sender)
    )
        (asserts! (>= stake-amount MIN_STAKE) ERR_INSUFFICIENT_STAKE)
        (asserts! (is-none (map-get? node-owners { owner: caller })) ERR_ALREADY_REGISTERED)
        (asserts! (> compute-power u0) ERR_INVALID_STATUS)
        (asserts! (> memory-gb u0) ERR_INVALID_STATUS)
        
        (try! (stx-transfer? stake-amount caller (as-contract tx-sender)))
        
        (map-set nodes
            { node-id: node-id }
            {
                owner: caller,
                compute-power: compute-power,
                memory-gb: memory-gb,
                status: NODE_STATUS_ACTIVE,
                stake-amount: stake-amount,
                reputation-score: u500,
                jobs-completed: u0,
                total-earned: u0,
                registered-at: burn-block-height
            }
        )
        
        (map-set node-owners { owner: caller } { node-id: node-id })
        (var-set next-node-id (+ node-id u1))
        (var-set total-nodes (+ (var-get total-nodes) u1))
        (ok node-id)
    )
)

(define-public (update-node-status (status uint))
    (let (
        (caller tx-sender)
        (node-data-opt (get-node-by-owner caller))
    )
        (asserts! (is-some node-data-opt) ERR_NODE_NOT_FOUND)
        (asserts! (or (is-eq status NODE_STATUS_ACTIVE) 
                      (is-eq status NODE_STATUS_OFFLINE)) ERR_INVALID_STATUS)
        
        (match (map-get? node-owners { owner: caller })
            owner-data
            (begin
                (match (get-node (get node-id owner-data))
                    node-data
                    (begin
                        (map-set nodes
                            { node-id: (get node-id owner-data) }
                            (merge node-data { status: status })
                        )
                        (ok true)
                    )
                    ERR_NODE_NOT_FOUND
                )
            )
            ERR_NODE_NOT_FOUND
        )
    )
)

(define-public (deregister-node)
    (let (
        (caller tx-sender)
    )
        (match (map-get? node-owners { owner: caller })
            owner-data
            (match (get-node (get node-id owner-data))
                node-data
                (begin
                    (asserts! (is-eq (get status node-data) NODE_STATUS_ACTIVE) ERR_NODE_BUSY)
                    (try! (as-contract (stx-transfer? (get stake-amount node-data) tx-sender caller)))
                    (map-delete nodes { node-id: (get node-id owner-data) })
                    (map-delete node-owners { owner: caller })
                    (var-set total-nodes (- (var-get total-nodes) u1))
                    (ok true)
                )
                ERR_NODE_NOT_FOUND
            )
            ERR_NODE_NOT_FOUND
        )
    )
)

;; Job Management
(define-public (submit-job (compute-required uint) (memory-required uint) (payment-amount uint))
    (let (
        (job-id (var-get next-job-id))
        (caller tx-sender)
        (expires-at (+ burn-block-height JOB_TIMEOUT_BLOCKS))
    )
        (asserts! (> compute-required u0) ERR_INVALID_STATUS)
        (asserts! (> memory-required u0) ERR_INVALID_STATUS)
        (asserts! (> payment-amount u0) ERR_INSUFFICIENT_PAYMENT)
        
        (try! (stx-transfer? payment-amount caller (as-contract tx-sender)))
        
        (map-set jobs
            { job-id: job-id }
            {
                submitter: caller,
                assigned-node: none,
                compute-required: compute-required,
                memory-required: memory-required,
                payment-amount: payment-amount,
                status: JOB_STATUS_PENDING,
                submitted-at: burn-block-height,
                expires-at: expires-at,
                completed-at: none,
                result-hash: none
            }
        )
        
        (map-set job-payments { job-id: job-id } { amount: payment-amount, paid: false })
        (var-set next-job-id (+ job-id u1))
        (var-set total-jobs (+ (var-get total-jobs) u1))
        (ok job-id)
    )
)

(define-public (accept-job (job-id uint))
    (let (
        (caller tx-sender)
    )
        (asserts! (not (is-job-expired job-id)) ERR_JOB_EXPIRED)
        
        (match (get-job job-id)
            job-data
            (begin
                (asserts! (is-eq (get status job-data) JOB_STATUS_PENDING) ERR_JOB_ALREADY_ASSIGNED)
                
                (match (map-get? node-owners { owner: caller })
                    owner-data
                    (match (get-node (get node-id owner-data))
                        node-data
                        (begin
                            (asserts! (is-eq (get status node-data) NODE_STATUS_ACTIVE) ERR_NODE_BUSY)
                            (asserts! (>= (get compute-power node-data) (get compute-required job-data)) ERR_INVALID_STATUS)
                            (asserts! (>= (get memory-gb node-data) (get memory-required job-data)) ERR_INVALID_STATUS)
                            
                            ;; Update job status and assign node
                            (map-set jobs
                                { job-id: job-id }
                                (merge job-data { 
                                    status: JOB_STATUS_ASSIGNED,
                                    assigned-node: (some (get node-id owner-data))
                                })
                            )
                            
                            ;; Update node status to busy
                            (map-set nodes
                                { node-id: (get node-id owner-data) }
                                (merge node-data { status: NODE_STATUS_BUSY })
                            )
                            (ok true)
                        )
                        ERR_NODE_NOT_FOUND
                    )
                    ERR_NODE_NOT_FOUND
                )
            )
            ERR_JOB_NOT_FOUND
        )
    )
)

(define-public (complete-job (job-id uint) (result-hash (buff 32)))
    (let (
        (caller tx-sender)
    )
        (match (get-job job-id)
            job-data
            (begin
                (asserts! (is-eq (get status job-data) JOB_STATUS_ASSIGNED) ERR_JOB_NOT_ASSIGNED)
                
                (match (map-get? node-owners { owner: caller })
                    owner-data
                    (match (get-node (get node-id owner-data))
                        node-data
                        (begin
                            (asserts! (is-some (get assigned-node job-data)) ERR_JOB_NOT_ASSIGNED)
                            (asserts! (is-eq (unwrap-panic (get assigned-node job-data)) (get node-id owner-data)) ERR_UNAUTHORIZED)
                            
                            (let (
                                (platform-fee (calculate-platform-fee (get payment-amount job-data)))
                                (node-reward (- (get payment-amount job-data) platform-fee))
                            )
                                ;; Update job as completed
                                (map-set jobs
                                    { job-id: job-id }
                                    (merge job-data {
                                        status: JOB_STATUS_COMPLETED,
                                        completed-at: (some burn-block-height),
                                        result-hash: (some result-hash)
                                    })
                                )
                                
                                ;; Update node statistics and set back to active
                                (map-set nodes
                                    { node-id: (get node-id owner-data) }
                                    (merge node-data {
                                        status: NODE_STATUS_ACTIVE,
                                        jobs-completed: (+ (get jobs-completed node-data) u1),
                                        total-earned: (+ (get total-earned node-data) node-reward)
                                    })
                                )
                                
                                ;; Transfer payment to node
                                (try! (as-contract (stx-transfer? node-reward tx-sender caller)))
                                
                                ;; Add platform fee to treasury
                                (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
                                
                                ;; Mark payment as completed
                                (map-set job-payments { job-id: job-id } { amount: node-reward, paid: true })
                                (ok true)
                            )
                        )
                        ERR_NODE_NOT_FOUND
                    )
                    ERR_NODE_NOT_FOUND
                )
            )
            ERR_JOB_NOT_FOUND
        )
    )
)

(define-public (cancel-job (job-id uint))
    (let (
        (caller tx-sender)
    )
        (match (get-job job-id)
            job-data
            (begin
                (asserts! (is-eq caller (get submitter job-data)) ERR_UNAUTHORIZED)
                (asserts! (is-eq (get status job-data) JOB_STATUS_PENDING) ERR_INVALID_STATUS)
                
                ;; Update job status
                (map-set jobs
                    { job-id: job-id }
                    (merge job-data { status: JOB_STATUS_CANCELLED })
                )
                
                ;; Refund payment to job submitter
                (try! (as-contract (stx-transfer? (get payment-amount job-data) tx-sender caller)))
                (ok true)
            )
            ERR_JOB_NOT_FOUND
        )
    )
)

;; Rating system
(define-public (rate-node (job-id uint) (rating uint))
    (let (
        (caller tx-sender)
    )
        (asserts! (and (>= rating u1) (<= rating u10)) ERR_INVALID_RATING)
        
        (match (get-job job-id)
            job-data
            (begin
                (asserts! (is-eq caller (get submitter job-data)) ERR_UNAUTHORIZED)
                (asserts! (is-eq (get status job-data) JOB_STATUS_COMPLETED) ERR_INVALID_STATUS)
                (asserts! (is-some (get assigned-node job-data)) ERR_JOB_NOT_ASSIGNED)
                
                (let (
                    (node-id (unwrap-panic (get assigned-node job-data)))
                )
                    (match (get-node node-id)
                        node-data
                        (begin
                            ;; Store the rating
                            (map-set node-ratings
                                { node-id: node-id, rater: caller }
                                { rating: rating, job-id: job-id }
                            )
                            
                            ;; Update node reputation
                            (let (
                                (new-reputation (calculate-reputation 
                                    (get reputation-score node-data) 
                                    rating 
                                    (get jobs-completed node-data)))
                            )
                                (map-set nodes
                                    { node-id: node-id }
                                    (merge node-data { reputation-score: new-reputation })
                                )
                                (ok true)
                            )
                        )
                        ERR_NODE_NOT_FOUND
                    )
                )
            )
            ERR_JOB_NOT_FOUND
        )
    )
)

;; Admin functions (contract owner only)
(define-public (withdraw-treasury (amount uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= amount (var-get platform-treasury)) ERR_INSUFFICIENT_PAYMENT)
        
        (try! (as-contract (stx-transfer? amount tx-sender CONTRACT_OWNER)))
        (var-set platform-treasury (- (var-get platform-treasury) amount))
        (ok true)
    )
)

;; title: edge-ai-network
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

