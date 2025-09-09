;; Patent Registry Smart Contract
;; A comprehensive contract for registering and managing patents on the blockchain

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-PATENT-NOT-FOUND (err u404))
(define-constant ERR-PATENT-ALREADY-EXISTS (err u409))
(define-constant ERR-INVALID-PARAMETERS (err u400))
(define-constant ERR-INSUFFICIENT-FUNDS (err u402))
(define-constant ERR-PATENT-EXPIRED (err u410))
(define-constant ERR-ALREADY-APPROVED (err u411))
(define-constant ERR-INVALID-STATUS (err u412))

;; Patent status enumeration
(define-constant STATUS-PENDING u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-EXPIRED u4)
(define-constant STATUS-TRANSFERRED u5)

;; Configuration constants
(define-constant FILING-FEE u1000000) ;; 1 STX in microSTX
(define-constant PATENT-DURATION u5256000) ;; ~10 years in blocks
(define-constant REVIEW-PERIOD u144) ;; ~1 day in blocks

;; Data Variables
(define-data-var next-patent-id uint u1)
(define-data-var total-patents uint u0)
(define-data-var total-fees-collected uint u0)

;; Data Maps
(define-map patents uint {
    title: (string-ascii 256),
    description: (string-ascii 1024),
    inventor: principal,
    document-hash: (buff 32),
    filing-block: uint,
    expiry-block: uint,
    status: uint,
    filing-fee-paid: uint,
    prior-art-checked: bool,
    approval-block: (optional uint),
    rejection-reason: (optional (string-ascii 512))
})

(define-map patent-ownership uint principal)
(define-map inventor-patents principal (list 100 uint))
(define-map patent-transfers uint {
    from: principal,
    to: principal,
    transfer-block: uint,
    transfer-fee: uint
})
(define-map patent-licensing uint {
    licensor: principal,
    licensee: principal,
    royalty-percentage: uint,
    license-duration: uint,
    license-start-block: uint
})

;; Search indices for efficient querying
(define-map title-index (string-ascii 256) (list 50 uint))
(define-map inventor-index principal (list 100 uint))
(define-map hash-index (buff 32) uint)

;; Private Functions

(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER))

(define-private (is-patent-owner (patent-id uint))
    (is-eq (some tx-sender) (map-get? patent-ownership patent-id)))

(define-private (is-valid-status (status uint))
    (and (>= status u1) (<= status u5)))

(define-private (calculate-expiry-block (filing-block uint))
    (+ filing-block PATENT-DURATION))

(define-private (is-patent-expired (patent-id uint))
    (match (map-get? patents patent-id)
        patent-data (>= block-height (get expiry-block patent-data))
        false))

(define-private (update-patent-indices (patent-id uint) (title (string-ascii 256)) (inventor principal))
    (begin
        ;; Update title index
        (let ((current-titles (default-to (list) (map-get? title-index title))))
            (map-set title-index title (unwrap! (as-max-len? (append current-titles patent-id) u50) (err u500))))
        ;; Update inventor index
        (let ((current-patents (default-to (list) (map-get? inventor-index inventor))))
            (map-set inventor-index inventor (unwrap! (as-max-len? (append current-patents patent-id) u100) (err u500))))
        (ok true)))

;; Read-only Functions

(define-read-only (get-patent (patent-id uint))
    (map-get? patents patent-id))

(define-read-only (get-patent-owner (patent-id uint))
    (map-get? patent-ownership patent-id))

(define-read-only (get-inventor-patents (inventor principal))
    (default-to (list) (map-get? inventor-patents inventor)))

(define-read-only (get-patents-by-title (title (string-ascii 256)))
    (default-to (list) (map-get? title-index title)))

(define-read-only (get-patent-by-hash (document-hash (buff 32)))
    (map-get? hash-index document-hash))

(define-read-only (get-contract-stats)
    {
        total-patents: (var-get total-patents),
        next-patent-id: (var-get next-patent-id),
        total-fees-collected: (var-get total-fees-collected),
        contract-owner: CONTRACT-OWNER
    })

(define-read-only (is-patent-valid (patent-id uint))
    (match (map-get? patents patent-id)
        patent-data (and 
            (is-eq (get status patent-data) STATUS-APPROVED)
            (< block-height (get expiry-block patent-data)))
        false))

(define-read-only (get-patent-transfer-history (patent-id uint))
    (map-get? patent-transfers patent-id))

(define-read-only (get-patent-license (patent-id uint))
    (map-get? patent-licensing patent-id))

;; Public Functions

(define-public (register-patent 
    (title (string-ascii 256))
    (description (string-ascii 1024))
    (document-hash (buff 32))
    )
    (let (
        (patent-id (var-get next-patent-id))
        (filing-block block-height)
        (expiry-block (calculate-expiry-block filing-block))
    )
    (begin
        ;; Validate parameters
        (asserts! (> (len title) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len description) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len document-hash) u0) ERR-INVALID-PARAMETERS)
        ;; Check for duplicate hash
        (asserts! (is-none (map-get? hash-index document-hash)) ERR-PATENT-ALREADY-EXISTS)
        ;; Check payment
        (asserts! (>= (stx-get-balance tx-sender) FILING-FEE) ERR-INSUFFICIENT-FUNDS)
        ;; Transfer filing fee
        (try! (stx-transfer? FILING-FEE tx-sender (as-contract tx-sender)))
        ;; Create patent record
        (map-set patents patent-id {
            title: title,
            description: description,
            inventor: tx-sender,
            document-hash: document-hash,
            filing-block: filing-block,
            expiry-block: expiry-block,
            status: STATUS-PENDING,
            filing-fee-paid: FILING-FEE,
            prior-art-checked: false,
            approval-block: none,
            rejection-reason: none
        })
        ;; Set ownership
        (map-set patent-ownership patent-id tx-sender)
        ;; Update inventor's patent list
        (let ((current-patents (default-to (list) (map-get? inventor-patents tx-sender))))
            (map-set inventor-patents tx-sender 
                (unwrap! (as-max-len? (append current-patents patent-id) u100) ERR-INVALID-PARAMETERS)))
        ;; Update search indices
        (try! (update-patent-indices patent-id title tx-sender))
        ;; Set hash index
        (map-set hash-index document-hash patent-id)
        ;; Update counters
        (var-set next-patent-id (+ patent-id u1))
        (var-set total-patents (+ (var-get total-patents) u1))
        (var-set total-fees-collected (+ (var-get total-fees-collected) FILING-FEE))
        (ok patent-id))))

(define-public (update-patent-status (patent-id uint) (new-status uint) (reason (optional (string-ascii 512))))
    (begin
        ;; Only contract owner can update status
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-status new-status) ERR-INVALID-STATUS)
        (match (map-get? patents patent-id)
            patent-data
            (begin
                ;; Cannot change status if already approved and trying to reject
                (asserts! (not (and (is-eq (get status patent-data) STATUS-APPROVED) 
                                   (is-eq new-status STATUS-REJECTED))) ERR-ALREADY-APPROVED)
                ;; Update patent record
                (map-set patents patent-id (merge patent-data {
                    status: new-status,
                    approval-block: (if (is-eq new-status STATUS-APPROVED) (some block-height) none),
                    rejection-reason: reason
                }))
                (ok true))
            ERR-PATENT-NOT-FOUND)))

(define-public (transfer-patent (patent-id uint) (recipient principal) (transfer-fee uint))
    (begin
        ;; Verify ownership
        (asserts! (is-patent-owner patent-id) ERR-NOT-AUTHORIZED)
        ;; Verify patent exists and is not expired
        (asserts! (not (is-patent-expired patent-id)) ERR-PATENT-EXPIRED)
        (match (map-get? patents patent-id)
            patent-data
            (begin
                ;; Only transfer approved patents
                (asserts! (is-eq (get status patent-data) STATUS-APPROVED) ERR-INVALID-STATUS)
                ;; Process transfer fee if specified
                (if (> transfer-fee u0)
                    (try! (stx-transfer? transfer-fee recipient tx-sender))
                    true)
                ;; Update ownership
                (map-set patent-ownership patent-id recipient)
                ;; Record transfer history
                (map-set patent-transfers patent-id {
                    from: tx-sender,
                    to: recipient,
                    transfer-block: block-height,
                    transfer-fee: transfer-fee
                })
                ;; Update patent status
                (map-set patents patent-id (merge patent-data {
                    status: STATUS-TRANSFERRED
                }))
                (ok true))
            ERR-PATENT-NOT-FOUND)))

(define-public (create-license 
    (patent-id uint) 
    (licensee principal) 
    (royalty-percentage uint) 
    (license-duration uint))
    (begin
        ;; Verify ownership
        (asserts! (is-patent-owner patent-id) ERR-NOT-AUTHORIZED)
        ;; Validate parameters
        (asserts! (<= royalty-percentage u100) ERR-INVALID-PARAMETERS)
        (asserts! (> license-duration u0) ERR-INVALID-PARAMETERS)
        ;; Verify patent is approved
        (match (map-get? patents patent-id)
            patent-data
            (begin
                (asserts! (is-eq (get status patent-data) STATUS-APPROVED) ERR-INVALID-STATUS)
                (asserts! (not (is-patent-expired patent-id)) ERR-PATENT-EXPIRED)
                ;; Create license agreement
                (map-set patent-licensing patent-id {
                    licensor: tx-sender,
                    licensee: licensee,
                    royalty-percentage: royalty-percentage,
                    license-duration: license-duration,
                    license-start-block: block-height
                })
                (ok true))
            ERR-PATENT-NOT-FOUND)))

(define-public (mark-prior-art-checked (patent-id uint))
    (begin
        ;; Only contract owner can mark prior art as checked
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (match (map-get? patents patent-id)
            patent-data
            (begin
                (map-set patents patent-id (merge patent-data {
                    prior-art-checked: true
                }))
                (ok true))
            ERR-PATENT-NOT-FOUND)))

;; Administrative Functions

(define-public (withdraw-fees (amount uint))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (<= amount (stx-get-balance (as-contract tx-sender))) ERR-INSUFFICIENT-FUNDS)
        (try! (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER)))
        (ok true)))

(define-public (update-filing-fee (new-fee uint))
    (begin
        (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
        ;; This would require a contract upgrade in practice
        (ok true)))


;; title: patent-registry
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

