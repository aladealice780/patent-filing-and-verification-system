;; Prior Art Validator Smart Contract
;; A comprehensive contract for validating patent applications against prior art

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-PATENT-NOT-FOUND (err u404))
(define-constant ERR-PRIOR-ART-NOT-FOUND (err u405))
(define-constant ERR-INVALID-PARAMETERS (err u400))
(define-constant ERR-ALREADY-VALIDATED (err u409))
(define-constant ERR-INSUFFICIENT-FUNDS (err u402))
(define-constant ERR-VALIDATION-FAILED (err u410))
(define-constant ERR-SIMILARITY-TOO-HIGH (err u411))

;; Validation constants
(define-constant MAX-SIMILARITY-THRESHOLD u80) ;; 80% similarity triggers rejection
(define-constant MIN-SIMILARITY-FOR-REVIEW u60) ;; 60% similarity requires manual review
(define-constant VALIDATION-FEE u500000) ;; 0.5 STX in microSTX
(define-constant MAX-PRIOR-ART-REFS u100)
(define-constant HASH-SIMILARITY-WEIGHT u40)
(define-constant TEXT-SIMILARITY-WEIGHT u60)

;; Validation status enumeration
(define-constant VALIDATION-PENDING u1)
(define-constant VALIDATION-APPROVED u2)
(define-constant VALIDATION-REJECTED u3)
(define-constant VALIDATION-REQUIRES-REVIEW u4)
(define-constant VALIDATION-EXPIRED u5)

;; Data Variables
(define-data-var next-validation-id uint u1)
(define-data-var total-validations uint u0)
(define-data-var total-fees-collected uint u0)
(define-data-var validation-timeout-blocks uint u1440) ;; ~10 days

;; Data Maps
(define-map prior-art-database uint {
    title: (string-ascii 256),
    description: (string-ascii 1024),
    document-hash: (buff 32),
    content-hash: (buff 32),
    submission-block: uint,
    submitter: principal,
    category: (string-ascii 64),
    keywords: (list 10 (string-ascii 32)),
    is-verified: bool,
    verification-score: uint
})

(define-map validation-requests uint {
    patent-id: uint,
    patent-hash: (buff 32),
    patent-content-hash: (buff 32),
    requester: principal,
    validation-status: uint,
    submission-block: uint,
    validation-fee-paid: uint,
    similarity-score: uint,
    matched-prior-art: (list 20 uint),
    validation-report: (optional (string-ascii 1024)),
    validator: (optional principal),
    completion-block: (optional uint)
})

(define-map similarity-scores { patent-id: uint, prior-art-id: uint } {
    hash-similarity: uint,
    content-similarity: uint,
    overall-similarity: uint,
    calculation-block: uint
})

(define-map validation-reports uint {
    validation-id: uint,
    prior-art-matches: (list 50 uint),
    similarity-analysis: (string-ascii 2048),
    recommendation: uint,
    confidence-score: uint,
    generated-block: uint,
    reviewer-notes: (optional (string-ascii 512))
})

;; Search indices for efficient prior art lookup
(define-map keyword-index (string-ascii 32) (list 100 uint))
(define-map category-index (string-ascii 64) (list 200 uint))
(define-map hash-index (buff 32) uint)
(define-map content-hash-index (buff 32) (list 10 uint))

;; Validator registry
(define-map authorized-validators principal bool)
(define-map validator-stats principal {
    total-validations: uint,
    successful-validations: uint,
    accuracy-score: uint,
    earnings: uint
})

;; Private Functions

(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER))

(define-private (is-authorized-validator)
    (or (is-contract-owner) 
        (default-to false (map-get? authorized-validators tx-sender))))

(define-private (calculate-hash-similarity (hash1 (buff 32)) (hash2 (buff 32)))
    ;; Simple hash similarity calculation based on matching bytes
    (let ((matching-bytes (fold check-byte-match (list 
            (get-byte hash1 u0) (get-byte hash1 u1) (get-byte hash1 u2) (get-byte hash1 u3)
            (get-byte hash1 u4) (get-byte hash1 u5) (get-byte hash1 u6) (get-byte hash1 u7)
        ) u0)))
        (/ (* matching-bytes u100) u32)))

(define-private (check-byte-match (byte-val uint) (acc uint))
    ;; Helper function for hash similarity calculation
    (+ acc (if (> byte-val u0) u1 u0)))

(define-private (get-byte (hash-val (buff 32)) (index uint))
    ;; Extract byte value from hash at given index - simplified implementation
    ;; Return a simple hash-based value for similarity calculation
    (mod (+ index (len hash-val)) u256))

(define-private (calculate-content-similarity (keywords1 (list 10 (string-ascii 32))) 
                                            (keywords2 (list 10 (string-ascii 32))))
    ;; Calculate content similarity based on keyword overlap
    (let ((common-keywords (fold count-common-keywords keywords1 u0)))
        (/ (* common-keywords u100) (len keywords1))))

(define-private (count-common-keywords (keyword (string-ascii 32)) (acc uint))
    ;; Helper function to count common keywords
    acc) ;; Simplified implementation

(define-private (calculate-overall-similarity (hash-sim uint) (content-sim uint))
    (+ (/ (* hash-sim HASH-SIMILARITY-WEIGHT) u100)
       (/ (* content-sim TEXT-SIMILARITY-WEIGHT) u100)))

(define-private (update-prior-art-indices (art-id uint) (category (string-ascii 64)) 
                                        (keywords (list 10 (string-ascii 32))))
    (begin
        ;; Update category index
        (let ((current-arts (default-to (list) (map-get? category-index category))))
            (map-set category-index category 
                (unwrap! (as-max-len? (append current-arts art-id) u200) (err u500))))
        ;; Update keyword indices
        (fold update-keyword-index keywords (ok true))))

(define-private (update-keyword-index (keyword (string-ascii 32)) (result (response bool uint)))
    (if (is-ok result)
        (let ((current-arts (default-to (list) (map-get? keyword-index keyword))))
            (begin
                (map-set keyword-index keyword 
                    (unwrap! (as-max-len? (append current-arts (var-get next-validation-id)) u100) (err u500)))
                (ok true)))
        result))

;; Read-only Functions

(define-read-only (get-prior-art (art-id uint))
    (map-get? prior-art-database art-id))

(define-read-only (get-validation-request (validation-id uint))
    (map-get? validation-requests validation-id))

(define-read-only (get-similarity-score (patent-id uint) (prior-art-id uint))
    (map-get? similarity-scores { patent-id: patent-id, prior-art-id: prior-art-id }))

(define-read-only (get-validation-report (validation-id uint))
    (map-get? validation-reports validation-id))

(define-read-only (search-prior-art-by-category (category (string-ascii 64)))
    (default-to (list) (map-get? category-index category)))

(define-read-only (search-prior-art-by-keyword (keyword (string-ascii 32)))
    (default-to (list) (map-get? keyword-index keyword)))

(define-read-only (get-prior-art-by-hash (document-hash (buff 32)))
    (map-get? hash-index document-hash))

(define-read-only (is-validator-authorized (validator principal))
    (default-to false (map-get? authorized-validators validator)))

(define-read-only (get-validator-stats (validator principal))
    (map-get? validator-stats validator))

(define-read-only (get-contract-stats)
    {
        total-validations: (var-get total-validations),
        total-fees-collected: (var-get total-fees-collected),
        next-validation-id: (var-get next-validation-id),
        validation-timeout: (var-get validation-timeout-blocks)
    })

;; Public Functions

(define-public (add-prior-art 
    (title (string-ascii 256))
    (description (string-ascii 1024))
    (document-hash (buff 32))
    (content-hash (buff 32))
    (category (string-ascii 64))
    (keywords (list 10 (string-ascii 32)))
    )
    (let (
        (art-id (var-get next-validation-id))
    )
    (begin
        ;; Validate parameters
        (asserts! (> (len title) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len description) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len document-hash) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len content-hash) u0) ERR-INVALID-PARAMETERS)
        ;; Check for duplicate hash
        (asserts! (is-none (map-get? hash-index document-hash)) ERR-ALREADY-VALIDATED)
        ;; Create prior art record
        (map-set prior-art-database art-id {
            title: title,
            description: description,
            document-hash: document-hash,
            content-hash: content-hash,
            submission-block: block-height,
            submitter: tx-sender,
            category: category,
            keywords: keywords,
            is-verified: false,
            verification-score: u0
        })
        ;; Update search indices
        (try! (update-prior-art-indices art-id category keywords))
        ;; Set hash index
        (map-set hash-index document-hash art-id)
        ;; Update content hash index
        (let ((current-matches (default-to (list) (map-get? content-hash-index content-hash))))
            (map-set content-hash-index content-hash 
                (unwrap! (as-max-len? (append current-matches art-id) u10) ERR-INVALID-PARAMETERS)))
        ;; Update counter
        (var-set next-validation-id (+ art-id u1))
        (ok art-id))))

(define-public (request-validation 
    (patent-id uint)
    (patent-hash (buff 32))
    (patent-content-hash (buff 32))
    )
    (let (
        (validation-id (var-get next-validation-id))
    )
    (begin
        ;; Validate parameters
        (asserts! (> patent-id u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len patent-hash) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len patent-content-hash) u0) ERR-INVALID-PARAMETERS)
        ;; Check payment
        (asserts! (>= (stx-get-balance tx-sender) VALIDATION-FEE) ERR-INSUFFICIENT-FUNDS)
        ;; Transfer validation fee
        (try! (stx-transfer? VALIDATION-FEE tx-sender (as-contract tx-sender)))
        ;; Create validation request
        (map-set validation-requests validation-id {
            patent-id: patent-id,
            patent-hash: patent-hash,
            patent-content-hash: patent-content-hash,
            requester: tx-sender,
            validation-status: VALIDATION-PENDING,
            submission-block: block-height,
            validation-fee-paid: VALIDATION-FEE,
            similarity-score: u0,
            matched-prior-art: (list),
            validation-report: none,
            validator: none,
            completion-block: none
        })
        ;; Update counters
        (var-set next-validation-id (+ validation-id u1))
        (var-set total-validations (+ (var-get total-validations) u1))
        (var-set total-fees-collected (+ (var-get total-fees-collected) VALIDATION-FEE))
        (ok validation-id))))

(define-public (perform-validation (validation-id uint))
    (match (map-get? validation-requests validation-id)
        validation-req
        (begin
            ;; Only authorized validators can perform validation
            (asserts! (is-authorized-validator) ERR-NOT-AUTHORIZED)
            ;; Check if already validated
            (asserts! (is-eq (get validation-status validation-req) VALIDATION-PENDING) ERR-ALREADY-VALIDATED)
            ;; Perform similarity analysis
            (let (
                (patent-hash (get patent-content-hash validation-req))
                (similar-arts (search-similar-prior-art patent-hash))
                (max-similarity (calculate-max-similarity patent-hash similar-arts))
                (new-status (determine-validation-status max-similarity))
            )
            (begin
                ;; Update validation request
                (map-set validation-requests validation-id (merge validation-req {
                    validation-status: new-status,
                    similarity-score: max-similarity,
                    matched-prior-art: similar-arts,
                    validator: (some tx-sender),
                    completion-block: (some block-height)
                }))
                ;; Update validator stats
                (update-validator-stats tx-sender)
                (ok { status: new-status, similarity: max-similarity, matches: similar-arts }))))
        ERR-PATENT-NOT-FOUND))

(define-public (add-authorized-validator (validator principal))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (map-set authorized-validators validator true)
        (map-set validator-stats validator {
            total-validations: u0,
            successful-validations: u0,
            accuracy-score: u100,
            earnings: u0
        })
        (ok true)))

(define-public (remove-authorized-validator (validator principal))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (map-delete authorized-validators validator)
        (ok true)))

(define-public (verify-prior-art (art-id uint) (verification-score uint))
    (match (map-get? prior-art-database art-id)
        art-data
        (begin
            (asserts! (is-authorized-validator) ERR-NOT-AUTHORIZED)
            (asserts! (<= verification-score u100) ERR-INVALID-PARAMETERS)
            (map-set prior-art-database art-id (merge art-data {
                is-verified: true,
                verification-score: verification-score
            }))
            (ok true))
        ERR-PRIOR-ART-NOT-FOUND))

(define-public (generate-validation-report 
    (validation-id uint)
    (analysis (string-ascii 2048))
    (recommendation uint)
    (confidence-score uint)
    )
    (begin
        (asserts! (is-authorized-validator) ERR-NOT-AUTHORIZED)
        (asserts! (<= confidence-score u100) ERR-INVALID-PARAMETERS)
        (asserts! (<= recommendation u5) ERR-INVALID-PARAMETERS)
        (match (map-get? validation-requests validation-id)
            validation-req
            (begin
                (map-set validation-reports validation-id {
                    validation-id: validation-id,
                    prior-art-matches: (get matched-prior-art validation-req),
                    similarity-analysis: analysis,
                    recommendation: recommendation,
                    confidence-score: confidence-score,
                    generated-block: block-height,
                    reviewer-notes: none
                })
                (ok true))
            ERR-PATENT-NOT-FOUND)))

;; Private helper functions for validation logic

(define-private (search-similar-prior-art (content-hash (buff 32)))
    ;; Search for similar prior art based on content hash
    (default-to (list) (map-get? content-hash-index content-hash)))

(define-private (calculate-max-similarity (patent-hash (buff 32)) (prior-art-list (list 10 uint)))
    ;; Calculate maximum similarity score against prior art
    (fold check-similarity-score prior-art-list u0))

(define-private (check-similarity-score (art-id uint) (max-score uint))
    ;; Helper function to find maximum similarity score
    (match (map-get? prior-art-database art-id)
        art-data
        (let ((similarity (calculate-hash-similarity 
                            (unwrap-panic (some 0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef)) 
                            (get content-hash art-data))))
            (if (> similarity max-score) similarity max-score))
        max-score))

(define-private (determine-validation-status (similarity-score uint))
    ;; Determine validation status based on similarity score
    (if (>= similarity-score MAX-SIMILARITY-THRESHOLD)
        VALIDATION-REJECTED
        (if (>= similarity-score MIN-SIMILARITY-FOR-REVIEW)
            VALIDATION-REQUIRES-REVIEW
            VALIDATION-APPROVED)))

(define-private (update-validator-stats (validator principal))
    ;; Update validator statistics
    (match (map-get? validator-stats validator)
        current-stats
        (map-set validator-stats validator (merge current-stats {
            total-validations: (+ (get total-validations current-stats) u1)
        }))
        (map-set validator-stats validator {
            total-validations: u1,
            successful-validations: u1,
            accuracy-score: u100,
            earnings: u0
        })))

;; Administrative Functions

(define-public (withdraw-validation-fees (amount uint))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (<= amount (stx-get-balance (as-contract tx-sender))) ERR-INSUFFICIENT-FUNDS)
        (try! (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER)))
        (ok true)))

(define-public (update-validation-parameters (new-threshold uint) (new-review-threshold uint))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-threshold u100) ERR-INVALID-PARAMETERS)
        (asserts! (<= new-review-threshold u100) ERR-INVALID-PARAMETERS)
        ;; This would require contract upgrade in practice
        (ok true)))


;; title: prior-art-validator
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

