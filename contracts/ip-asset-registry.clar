;; IP Asset Registry Contract
;; Manages registration, cataloging, and verification of intellectual property assets

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))

;; Data Variables
(define-data-var next-asset-id uint u1)
(define-data-var registry-fee uint u1000000) ;; 1 STX
(define-data-var platform-revenue uint u0)

;; Data Maps
(define-map ip-assets
    { asset-id: uint }
    {
        owner: principal,
        asset-type: (string-ascii 20), ;; "patent", "trademark", "copyright", "trade-secret"
        title: (string-utf8 100),
        description: (string-utf8 500),
        registration-number: (string-ascii 50),
        jurisdiction: (string-ascii 30),
        filing-date: uint,
        expiry-date: uint,
        status: (string-ascii 20), ;; "pending", "active", "expired", "disputed"
        value-estimate: uint,
        licensing-available: bool,
        created-at: uint,
        updated-at: uint
    }
)

(define-map asset-metadata
    { asset-id: uint }
    {
        document-hash: (buff 32),
        inventors: (list 10 (string-utf8 50)),
        keywords: (list 20 (string-ascii 30)),
        classification-codes: (list 10 (string-ascii 20)),
        priority-claims: (list 5 (string-ascii 50)),
        related-assets: (list 10 uint)
    }
)

(define-map owner-assets
    { owner: principal }
    { asset-ids: (list 100 uint) }
)

(define-map asset-transfers
    { transfer-id: uint }
    {
        asset-id: uint,
        from-owner: principal,
        to-owner: principal,
        transfer-price: uint,
        timestamp: uint,
        status: (string-ascii 20)
    }
)

(define-map asset-valuations
    { asset-id: uint }
    {
        market-value: uint,
        licensing-revenue: uint,
        valuation-date: uint,
        evaluator: principal,
        confidence-score: uint
    }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender contract-owner)
)

(define-private (is-asset-owner (asset-id uint) (sender principal))
    (match (map-get? ip-assets { asset-id: asset-id })
        asset (is-eq (get owner asset) sender)
        false
    )
)

;; Utility Functions
(define-private (get-current-time)
    burn-block-height ;; Using block height as timestamp proxy
)

(define-private (add-asset-to-owner (owner principal) (asset-id uint))
    (let ((current-assets (default-to (list) (get asset-ids (map-get? owner-assets { owner: owner })))))
        (ok (map-set owner-assets { owner: owner }
            { asset-ids: (unwrap! (as-max-len? (append current-assets asset-id) u100) (err u999)) }
        ))
    )
)

;; Public Functions
(define-public (register-ip-asset
    (asset-type (string-ascii 20))
    (title (string-utf8 100))
    (description (string-utf8 500))
    (registration-number (string-ascii 50))
    (jurisdiction (string-ascii 30))
    (filing-date uint)
    (expiry-date uint)
    (value-estimate uint)
    (licensing-available bool)
    (document-hash (buff 32))
    (inventors (list 10 (string-utf8 50)))
    (keywords (list 20 (string-ascii 30)))
)
    (let (
        (asset-id (var-get next-asset-id))
        (current-time (get-current-time))
    )
        ;; Validate input
        (asserts! (> (len title) u0) err-invalid-input)
        (asserts! (> (len description) u0) err-invalid-input)
        
        ;; Transfer registration fee
        (try! (stx-transfer? (var-get registry-fee) tx-sender contract-owner))
        
        ;; Create IP asset record
        (map-set ip-assets { asset-id: asset-id }
            {
                owner: tx-sender,
                asset-type: asset-type,
                title: title,
                description: description,
                registration-number: registration-number,
                jurisdiction: jurisdiction,
                filing-date: filing-date,
                expiry-date: expiry-date,
                status: "active",
                value-estimate: value-estimate,
                licensing-available: licensing-available,
                created-at: current-time,
                updated-at: current-time
            }
        )
        
        ;; Store metadata
        (map-set asset-metadata { asset-id: asset-id }
            {
                document-hash: document-hash,
                inventors: inventors,
                keywords: keywords,
                classification-codes: (list),
                priority-claims: (list),
                related-assets: (list)
            }
        )
        
        ;; Add to owner's portfolio
        (try! (add-asset-to-owner tx-sender asset-id))
        
        ;; Update counters
        (var-set next-asset-id (+ asset-id u1))
        (var-set platform-revenue (+ (var-get platform-revenue) (var-get registry-fee)))
        
        (print { event: "ip-asset-registered", asset-id: asset-id, owner: tx-sender })
        (ok asset-id)
    )
)

(define-public (update-asset-status (asset-id uint) (new-status (string-ascii 20)))
    (let ((asset (unwrap! (map-get? ip-assets { asset-id: asset-id }) err-not-found)))
        (asserts! (is-asset-owner asset-id tx-sender) err-unauthorized)
        
        (map-set ip-assets { asset-id: asset-id }
            (merge asset {
                status: new-status,
                updated-at: (get-current-time)
            })
        )
        
        (print { event: "asset-status-updated", asset-id: asset-id, status: new-status })
        (ok true)
    )
)

(define-public (transfer-asset (asset-id uint) (new-owner principal) (transfer-price uint))
    (let (
        (asset (unwrap! (map-get? ip-assets { asset-id: asset-id }) err-not-found))
        (current-time (get-current-time))
    )
        (asserts! (is-asset-owner asset-id tx-sender) err-unauthorized)
        (asserts! (not (is-eq tx-sender new-owner)) err-invalid-input)
        
        ;; Process payment if price > 0
        (if (> transfer-price u0)
            (try! (stx-transfer? transfer-price new-owner tx-sender))
            true
        )
        
        ;; Update asset ownership
        (map-set ip-assets { asset-id: asset-id }
            (merge asset {
                owner: new-owner,
                updated-at: current-time
            })
        )
        
        ;; Record transfer
        (map-set asset-transfers { transfer-id: asset-id }
            {
                asset-id: asset-id,
                from-owner: tx-sender,
                to-owner: new-owner,
                transfer-price: transfer-price,
                timestamp: current-time,
                status: "completed"
            }
        )
        
        ;; Update owner portfolios
        (try! (add-asset-to-owner new-owner asset-id))
        
        (print { event: "asset-transferred", asset-id: asset-id, from: tx-sender, to: new-owner, price: transfer-price })
        (ok true)
    )
)

(define-public (update-valuation (asset-id uint) (market-value uint) (confidence-score uint))
    (let ((asset (unwrap! (map-get? ip-assets { asset-id: asset-id }) err-not-found)))
        (asserts! (is-asset-owner asset-id tx-sender) err-unauthorized)
        (asserts! (<= confidence-score u100) err-invalid-input)
        
        (map-set asset-valuations { asset-id: asset-id }
            {
                market-value: market-value,
                licensing-revenue: u0,
                valuation-date: (get-current-time),
                evaluator: tx-sender,
                confidence-score: confidence-score
            }
        )
        
        (print { event: "valuation-updated", asset-id: asset-id, value: market-value })
        (ok true)
    )
)

(define-public (toggle-licensing-availability (asset-id uint))
    (let ((asset (unwrap! (map-get? ip-assets { asset-id: asset-id }) err-not-found)))
        (asserts! (is-asset-owner asset-id tx-sender) err-unauthorized)
        
        (map-set ip-assets { asset-id: asset-id }
            (merge asset {
                licensing-available: (not (get licensing-available asset)),
                updated-at: (get-current-time)
            })
        )
        
        (print { event: "licensing-availability-toggled", asset-id: asset-id })
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-asset-info (asset-id uint))
    (map-get? ip-assets { asset-id: asset-id })
)

(define-read-only (get-asset-metadata (asset-id uint))
    (map-get? asset-metadata { asset-id: asset-id })
)

(define-read-only (get-owner-assets (owner principal))
    (map-get? owner-assets { owner: owner })
)

(define-read-only (get-asset-valuation (asset-id uint))
    (map-get? asset-valuations { asset-id: asset-id })
)

(define-read-only (get-transfer-info (transfer-id uint))
    (map-get? asset-transfers { transfer-id: transfer-id })
)

(define-read-only (get-registry-stats)
    {
        total-assets: (- (var-get next-asset-id) u1),
        registry-fee: (var-get registry-fee),
        platform-revenue: (var-get platform-revenue)
    }
)

(define-read-only (is-licensing-available (asset-id uint))
    (match (map-get? ip-assets { asset-id: asset-id })
        asset (get licensing-available asset)
        false
    )
)

;; Admin Functions
(define-public (set-registry-fee (new-fee uint))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (var-set registry-fee new-fee)
        (print { event: "registry-fee-updated", new-fee: new-fee })
        (ok true)
    )
)

(define-public (withdraw-revenue (amount uint))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (asserts! (<= amount (var-get platform-revenue)) err-invalid-input)
        
        (try! (stx-transfer? amount (as-contract tx-sender) contract-owner))
        (var-set platform-revenue (- (var-get platform-revenue) amount))
        
        (print { event: "revenue-withdrawn", amount: amount })
        (ok true)
    )
)

