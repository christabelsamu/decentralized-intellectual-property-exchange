;; Automated Licensing Engine Contract
;; Automates IP licensing agreements, negotiations, and royalty distributions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-license-expired (err u105))
(define-constant err-insufficient-funds (err u106))
(define-constant err-license-exists (err u107))

;; Data Variables
(define-data-var next-license-id uint u1)
(define-data-var platform-fee-rate uint u250) ;; 2.5%
(define-data-var total-royalties-paid uint u0)
(define-data-var active-licenses-count uint u0)

;; Data Maps
(define-map license-agreements
    { license-id: uint }
    {
        asset-id: uint,
        licensor: principal,
        licensee: principal,
        license-type: (string-ascii 30), ;; "exclusive", "non-exclusive", "sole"
        usage-scope: (string-ascii 100), ;; "commercial", "research", "manufacturing"
        territory: (string-ascii 50),
        start-date: uint,
        end-date: uint,
        royalty-rate: uint, ;; basis points (100 = 1%)
        minimum-payment: uint,
        upfront-fee: uint,
        payment-schedule: (string-ascii 20), ;; "monthly", "quarterly", "annual"
        status: (string-ascii 20), ;; "active", "expired", "terminated", "pending"
        created-at: uint,
        updated-at: uint
    }
)

(define-map licensing-terms
    { asset-id: uint }
    {
        base-royalty-rate: uint,
        minimum-license-fee: uint,
        maximum-exclusivity-period: uint,
        allowed-territories: (list 10 (string-ascii 30)),
        restricted-uses: (list 5 (string-ascii 50)),
        auto-renewal: bool,
        negotiable: bool
    }
)

(define-map royalty-payments
    { payment-id: uint }
    {
        license-id: uint,
        payer: principal,
        recipient: principal,
        amount: uint,
        period-start: uint,
        period-end: uint,
        payment-date: uint,
        status: (string-ascii 20)
    }
)

(define-map license-usage-reports
    { report-id: uint }
    {
        license-id: uint,
        reporting-period: uint,
        usage-volume: uint,
        revenue-generated: uint,
        royalty-owed: uint,
        reported-by: principal,
        verified: bool,
        submission-date: uint
    }
)

(define-map compliance-violations
    { violation-id: uint }
    {
        license-id: uint,
        violation-type: (string-ascii 50),
        description: (string-utf8 200),
        severity: (string-ascii 20), ;; "minor", "major", "critical"
        detected-date: uint,
        resolved: bool,
        penalty-amount: uint
    }
)

(define-map asset-licensees
    { asset-id: uint }
    { licensee-list: (list 50 principal) }
)

(define-map licensee-agreements
    { licensee: principal }
    { license-ids: (list 100 uint) }
)

;; Private Functions
(define-private (is-contract-owner)
    (is-eq tx-sender contract-owner)
)

(define-private (get-current-time)
    burn-block-height
)

(define-private (calculate-royalty (revenue uint) (rate uint))
    (/ (* revenue rate) u10000) ;; rate is in basis points
)

(define-private (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-rate)) u10000)
)

(define-private (is-license-active (license-id uint))
    (match (map-get? license-agreements { license-id: license-id })
        license
            (and 
                (is-eq (get status license) "active")
                (>= (get-current-time) (get start-date license))
                (<= (get-current-time) (get end-date license))
            )
        false
    )
)

(define-private (add-licensee-to-asset (asset-id uint) (licensee principal))
    (let ((current-licensees (default-to (list) (get licensee-list (map-get? asset-licensees { asset-id: asset-id })))))
        (ok (map-set asset-licensees { asset-id: asset-id }
            { licensee-list: (unwrap! (as-max-len? (append current-licensees licensee) u50) (err u999)) }
        ))
    )
)

(define-private (add-license-to-licensee (licensee principal) (license-id uint))
    (let ((current-licenses (default-to (list) (get license-ids (map-get? licensee-agreements { licensee: licensee })))))
        (ok (map-set licensee-agreements { licensee: licensee }
            { license-ids: (unwrap! (as-max-len? (append current-licenses license-id) u100) (err u999)) }
        ))
    )
)

;; Public Functions
(define-public (set-licensing-terms
    (asset-id uint)
    (base-royalty-rate uint)
    (minimum-license-fee uint)
    (maximum-exclusivity-period uint)
    (allowed-territories (list 10 (string-ascii 30)))
    (restricted-uses (list 5 (string-ascii 50)))
    (auto-renewal bool)
    (negotiable bool)
)
    (begin
        ;; Note: In a real implementation, we'd verify asset ownership via cross-contract call
        ;; For now, we assume the caller owns the asset
        
        (asserts! (> base-royalty-rate u0) err-invalid-input)
        (asserts! (<= base-royalty-rate u5000) err-invalid-input) ;; Max 50%
        
        (map-set licensing-terms { asset-id: asset-id }
            {
                base-royalty-rate: base-royalty-rate,
                minimum-license-fee: minimum-license-fee,
                maximum-exclusivity-period: maximum-exclusivity-period,
                allowed-territories: allowed-territories,
                restricted-uses: restricted-uses,
                auto-renewal: auto-renewal,
                negotiable: negotiable
            }
        )
        
        (print { event: "licensing-terms-set", asset-id: asset-id, royalty-rate: base-royalty-rate })
        (ok true)
    )
)

(define-public (request-license
    (asset-id uint)
    (license-type (string-ascii 30))
    (usage-scope (string-ascii 100))
    (territory (string-ascii 50))
    (duration-blocks uint)
    (proposed-royalty-rate uint)
    (upfront-payment uint)
)
    (let (
        (license-id (var-get next-license-id))
        (current-time (get-current-time))
        (end-date (+ current-time duration-blocks))
        (terms (map-get? licensing-terms { asset-id: asset-id }))
    )
        (asserts! (is-some terms) err-not-found)
        (asserts! (> duration-blocks u0) err-invalid-input)
        
        ;; Process upfront payment if required
        (if (> upfront-payment u0)
            (begin
                (try! (stx-transfer? upfront-payment tx-sender contract-owner))
                true
            )
            true
        )
        
        ;; Create license agreement
        (map-set license-agreements { license-id: license-id }
            {
                asset-id: asset-id,
                licensor: contract-owner, ;; Simplified - would get from asset registry
                licensee: tx-sender,
                license-type: license-type,
                usage-scope: usage-scope,
                territory: territory,
                start-date: current-time,
                end-date: end-date,
                royalty-rate: proposed-royalty-rate,
                minimum-payment: u0,
                upfront-fee: upfront-payment,
                payment-schedule: "monthly",
                status: "active",
                created-at: current-time,
                updated-at: current-time
            }
        )
        
        ;; Update tracking maps
        (try! (add-licensee-to-asset asset-id tx-sender))
        (try! (add-license-to-licensee tx-sender license-id))
        
        ;; Update counters
        (var-set next-license-id (+ license-id u1))
        (var-set active-licenses-count (+ (var-get active-licenses-count) u1))
        
        (print { event: "license-granted", license-id: license-id, asset-id: asset-id, licensee: tx-sender })
        (ok license-id)
    )
)

(define-public (pay-royalties (license-id uint) (revenue uint) (period-start uint) (period-end uint))
    (let (
        (license (unwrap! (map-get? license-agreements { license-id: license-id }) err-not-found))
        (royalty-amount (calculate-royalty revenue (get royalty-rate license)))
        (platform-fee (calculate-platform-fee royalty-amount))
        (net-royalty (- royalty-amount platform-fee))
        (payment-id license-id) ;; Simplified payment ID
        (current-time (get-current-time))
    )
        (asserts! (is-eq tx-sender (get licensee license)) err-unauthorized)
        (asserts! (is-license-active license-id) err-license-expired)
        (asserts! (> revenue u0) err-invalid-input)
        
        ;; Transfer royalty payment
        (try! (stx-transfer? royalty-amount tx-sender (as-contract tx-sender)))
        
        ;; Distribute payments
        (try! (as-contract (stx-transfer? net-royalty tx-sender (get licensor license))))
        (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
        
        ;; Record payment
        (map-set royalty-payments { payment-id: payment-id }
            {
                license-id: license-id,
                payer: tx-sender,
                recipient: (get licensor license),
                amount: net-royalty,
                period-start: period-start,
                period-end: period-end,
                payment-date: current-time,
                status: "completed"
            }
        )
        
        ;; Update totals
        (var-set total-royalties-paid (+ (var-get total-royalties-paid) royalty-amount))
        
        (print { event: "royalty-paid", license-id: license-id, amount: net-royalty, revenue: revenue })
        (ok true)
    )
)

(define-public (submit-usage-report
    (license-id uint)
    (usage-volume uint)
    (revenue-generated uint)
    (reporting-period uint)
)
    (let (
        (license (unwrap! (map-get? license-agreements { license-id: license-id }) err-not-found))
        (royalty-owed (calculate-royalty revenue-generated (get royalty-rate license)))
        (report-id (get-current-time)) ;; Simplified report ID
    )
        (asserts! (is-eq tx-sender (get licensee license)) err-unauthorized)
        (asserts! (is-license-active license-id) err-license-expired)
        
        (map-set license-usage-reports { report-id: report-id }
            {
                license-id: license-id,
                reporting-period: reporting-period,
                usage-volume: usage-volume,
                revenue-generated: revenue-generated,
                royalty-owed: royalty-owed,
                reported-by: tx-sender,
                verified: false,
                submission-date: (get-current-time)
            }
        )
        
        (print { event: "usage-report-submitted", license-id: license-id, revenue: revenue-generated })
        (ok report-id)
    )
)

(define-public (terminate-license (license-id uint))
    (let ((license (unwrap! (map-get? license-agreements { license-id: license-id }) err-not-found)))
        (asserts! 
            (or 
                (is-eq tx-sender (get licensor license))
                (is-eq tx-sender (get licensee license))
            )
            err-unauthorized
        )
        
        (map-set license-agreements { license-id: license-id }
            (merge license {
                status: "terminated",
                updated-at: (get-current-time)
            })
        )
        
        (var-set active-licenses-count (- (var-get active-licenses-count) u1))
        
        (print { event: "license-terminated", license-id: license-id })
        (ok true)
    )
)

(define-public (report-compliance-violation
    (license-id uint)
    (violation-type (string-ascii 50))
    (description (string-utf8 200))
    (severity (string-ascii 20))
    (penalty-amount uint)
)
    (let (
        (license (unwrap! (map-get? license-agreements { license-id: license-id }) err-not-found))
        (violation-id (get-current-time))
    )
        (asserts! (is-eq tx-sender (get licensor license)) err-unauthorized)
        
        (map-set compliance-violations { violation-id: violation-id }
            {
                license-id: license-id,
                violation-type: violation-type,
                description: description,
                severity: severity,
                detected-date: (get-current-time),
                resolved: false,
                penalty-amount: penalty-amount
            }
        )
        
        (print { event: "violation-reported", license-id: license-id, severity: severity })
        (ok violation-id)
    )
)

;; Read-only Functions
(define-read-only (get-license-info (license-id uint))
    (map-get? license-agreements { license-id: license-id })
)

(define-read-only (get-licensing-terms (asset-id uint))
    (map-get? licensing-terms { asset-id: asset-id })
)

(define-read-only (get-royalty-payment (payment-id uint))
    (map-get? royalty-payments { payment-id: payment-id })
)

(define-read-only (get-usage-report (report-id uint))
    (map-get? license-usage-reports { report-id: report-id })
)

(define-read-only (get-asset-licensees (asset-id uint))
    (map-get? asset-licensees { asset-id: asset-id })
)

(define-read-only (get-licensee-agreements (licensee principal))
    (map-get? licensee-agreements { licensee: licensee })
)

(define-read-only (get-platform-stats)
    {
        total-licenses: (- (var-get next-license-id) u1),
        active-licenses: (var-get active-licenses-count),
        total-royalties-paid: (var-get total-royalties-paid),
        platform-fee-rate: (var-get platform-fee-rate)
    }
)

(define-read-only (calculate-licensing-cost (asset-id uint) (revenue uint))
    (match (map-get? licensing-terms { asset-id: asset-id })
        terms
            {
                royalty-amount: (calculate-royalty revenue (get base-royalty-rate terms)),
                minimum-fee: (get minimum-license-fee terms),
                platform-fee: (calculate-platform-fee (calculate-royalty revenue (get base-royalty-rate terms)))
            }
        { royalty-amount: u0, minimum-fee: u0, platform-fee: u0 }
    )
)

;; Admin Functions
(define-public (set-platform-fee-rate (new-rate uint))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (asserts! (<= new-rate u1000) err-invalid-input) ;; Max 10%
        
        (var-set platform-fee-rate new-rate)
        (print { event: "platform-fee-updated", new-rate: new-rate })
        (ok true)
    )
)

(define-public (verify-usage-report (report-id uint) (approved bool))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        
        (match (map-get? license-usage-reports { report-id: report-id })
            report
                (begin
                    (map-set license-usage-reports { report-id: report-id }
                        (merge report { verified: approved })
                    )
                    (print { event: "report-verified", report-id: report-id, approved: approved })
                    (ok true)
                )
            err-not-found
        )
    )
)

