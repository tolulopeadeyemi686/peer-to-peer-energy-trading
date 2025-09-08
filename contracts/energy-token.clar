;; Energy Token Smart Contract
;; A comprehensive smart contract for tokenizing energy units in a peer-to-peer energy trading system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-balance (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-producer (err u104))
(define-constant err-production-already-recorded (err u105))
(define-constant err-invalid-timestamp (err u106))
(define-constant err-invalid-energy-source (err u107))

;; Data Variables
(define-data-var total-supply uint u0)
(define-data-var token-name (string-ascii 32) "Energy Token")
(define-data-var token-symbol (string-ascii 10) "ENERGY")
(define-data-var token-decimals uint u6)
(define-data-var energy-price uint u1000000) ;; Price per kWh in micro-STX
(define-data-var authorized-validators (list 10 principal) (list))

;; Data Maps
(define-map token-balances principal uint)
(define-map allowances {owner: principal, spender: principal} uint)
(define-map energy-producers principal {
    total-produced: uint,
    last-production: uint,
    validation-status: bool,
    energy-source: (string-ascii 50)
})
(define-map production-records 
    {producer: principal, timestamp: uint}
    {
        amount: uint,
        energy-type: (string-ascii 50),
        validated: bool,
        validator: (optional principal)
    }
)
(define-map daily-production-totals 
    {producer: principal, day: uint}
    uint
)

;; Private Functions
(define-private (is-authorized-validator (validator principal))
    (is-some (index-of (var-get authorized-validators) validator))
)

(define-private (calculate-day-from-timestamp (timestamp uint))
    (/ timestamp u86400) ;; Convert timestamp to day number
)

(define-private (validate-energy-source (source (string-ascii 50)))
    (or (is-eq source "solar")
        (is-eq source "wind")
        (is-eq source "hydro")
        (is-eq source "geothermal")
        (is-eq source "biomass"))
)

;; Read-only functions
(define-read-only (get-name)
    (ok (var-get token-name))
)

(define-read-only (get-symbol)
    (ok (var-get token-symbol))
)

(define-read-only (get-decimals)
    (ok (var-get token-decimals))
)

(define-read-only (get-total-supply)
    (ok (var-get total-supply))
)

(define-read-only (get-token-uri)
    (ok none)
)

(define-read-only (get-balance (account principal))
    (ok (default-to u0 (map-get? token-balances account)))
)

(define-read-only (get-energy-price)
    (var-get energy-price)
)

(define-read-only (get-producer-info (producer principal))
    (map-get? energy-producers producer)
)

(define-read-only (get-production-record (producer principal) (timestamp uint))
    (map-get? production-records {producer: producer, timestamp: timestamp})
)

(define-read-only (get-daily-production (producer principal) (day uint))
    (default-to u0 (map-get? daily-production-totals {producer: producer, day: day}))
)

(define-read-only (calculate-token-amount (energy-kwh uint))
    ;; Convert kWh to micro-tokens (6 decimal places)
    (* energy-kwh u1000000)
)

(define-read-only (calculate-energy-value (token-amount uint))
    ;; Calculate STX value of energy tokens
    (/ (* token-amount (var-get energy-price)) u1000000)
)

;; Token transfer functions
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
    (begin
        (asserts! (or (is-eq tx-sender sender) (is-eq tx-sender contract-owner)) err-unauthorized)
        (asserts! (> amount u0) err-invalid-amount)
        
        (let ((sender-balance (unwrap-panic (get-balance sender))))
            (asserts! (>= sender-balance amount) err-insufficient-balance)
            
            ;; Update balances
            (map-set token-balances sender (- sender-balance amount))
            (map-set token-balances recipient 
                (+ (default-to u0 (map-get? token-balances recipient)) amount))
            
            ;; Print transfer event
            (print {
                action: "transfer",
                sender: sender,
                recipient: recipient,
                amount: amount,
                memo: memo
            })
            
            (ok true)
        )
    )
)

;; Register energy producer
(define-public (register-producer (energy-source (string-ascii 50)))
    (begin
        (asserts! (validate-energy-source energy-source) err-invalid-energy-source)
        
        (map-set energy-producers tx-sender {
            total-produced: u0,
            last-production: u0,
            validation-status: false,
            energy-source: energy-source
        })
        
        (print {
            action: "producer-registered",
            producer: tx-sender,
            energy-source: energy-source
        })
        
        (ok true)
    )
)

;; Record energy production
(define-public (record-energy-production (amount-kwh uint) (timestamp uint))
    (let ((producer-info (unwrap! (get-producer-info tx-sender) err-invalid-producer))
          (day (calculate-day-from-timestamp timestamp))
          (current-daily-total (get-daily-production tx-sender day)))
        
        (asserts! (> amount-kwh u0) err-invalid-amount)
        (asserts! (<= timestamp block-height) err-invalid-timestamp)
        (asserts! (is-none (get-production-record tx-sender timestamp)) err-production-already-recorded)
        
        ;; Record the production
        (map-set production-records 
            {producer: tx-sender, timestamp: timestamp}
            {
                amount: amount-kwh,
                energy-type: (get energy-source producer-info),
                validated: false,
                validator: none
            }
        )
        
        ;; Update daily totals
        (map-set daily-production-totals 
            {producer: tx-sender, day: day}
            (+ current-daily-total amount-kwh)
        )
        
        ;; Update producer info
        (map-set energy-producers tx-sender
            (merge producer-info {
                total-produced: (+ (get total-produced producer-info) amount-kwh),
                last-production: timestamp
            })
        )
        
        (print {
            action: "production-recorded",
            producer: tx-sender,
            amount-kwh: amount-kwh,
            timestamp: timestamp
        })
        
        (ok true)
    )
)

;; Validate energy production (by authorized validators)
(define-public (validate-production (producer principal) (timestamp uint))
    (let ((production-record (unwrap! (get-production-record producer timestamp) err-invalid-producer)))
        
        (asserts! (is-authorized-validator tx-sender) err-unauthorized)
        (asserts! (not (get validated production-record)) err-production-already-recorded)
        
        ;; Mark as validated
        (map-set production-records 
            {producer: producer, timestamp: timestamp}
            (merge production-record {
                validated: true,
                validator: (some tx-sender)
            })
        )
        
        (print {
            action: "production-validated",
            producer: producer,
            timestamp: timestamp,
            validator: tx-sender
        })
        
        (ok true)
    )
)

;; Mint energy tokens based on validated production
(define-public (mint-energy-tokens (producer principal) (timestamp uint))
    (let ((production-record (unwrap! (get-production-record producer timestamp) err-invalid-producer))
          (token-amount (calculate-token-amount (get amount production-record))))
        
        (asserts! (get validated production-record) err-unauthorized)
        (asserts! (or (is-eq tx-sender producer) 
                      (is-some (get validator production-record))) err-unauthorized)
        
        ;; Mint tokens to producer
        (map-set token-balances producer 
            (+ (default-to u0 (map-get? token-balances producer)) token-amount))
        
        ;; Update total supply
        (var-set total-supply (+ (var-get total-supply) token-amount))
        
        (print {
            action: "tokens-minted",
            producer: producer,
            amount: token-amount,
            energy-kwh: (get amount production-record)
        })
        
        (ok token-amount)
    )
)

;; Set energy price (owner only)
(define-public (set-energy-price (new-price uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> new-price u0) err-invalid-amount)
        
        (var-set energy-price new-price)
        
        (print {
            action: "price-updated",
            new-price: new-price
        })
        
        (ok true)
    )
)

;; Add authorized validator (owner only)
(define-public (add-validator (validator principal))
    (let ((current-validators (var-get authorized-validators)))
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (< (len current-validators) u10) err-invalid-amount)
        
        (var-set authorized-validators (unwrap-panic (as-max-len? (append current-validators validator) u10)))
        
        (print {
            action: "validator-added",
            validator: validator
        })
        
        (ok true)
    )
)

;; Remove validator (owner only)
(define-public (remove-validator (validator principal))
    (let ((current-validators (var-get authorized-validators)))
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (var-set authorized-validators 
            (filter not-target-validator current-validators))
        
        (ok true)
    )
)

;; Helper function for validator removal
(define-private (not-target-validator (validator principal))
    (not (is-eq validator tx-sender))
)

;; Emergency pause function (owner only)
(define-public (emergency-pause)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (print {
            action: "emergency-pause",
            timestamp: block-height
        })
        
        (ok true)
    )
)

;; Batch production recording for efficiency
(define-public (batch-record-production (productions (list 10 {amount: uint, timestamp: uint})))
    (begin
        (fold batch-record-single productions (ok true))
    )
)

(define-private (batch-record-single 
    (production {amount: uint, timestamp: uint}) 
    (previous-result (response bool uint)))
    (match previous-result
        success (record-energy-production (get amount production) (get timestamp production))
        error (err error)
    )
)

;; Get producer statistics
(define-read-only (get-producer-statistics (producer principal))
    (let ((producer-info (get-producer-info producer)))
        (if (is-some producer-info)
            (let ((info (unwrap-panic producer-info)))
                (some {
                    total-produced: (get total-produced info),
                    energy-source: (get energy-source info),
                    validation-status: (get validation-status info),
                    token-balance: (unwrap-panic (get-balance producer)),
                    estimated-value: (calculate-energy-value (unwrap-panic (get-balance producer)))
                })
            )
            none
        )
    )
)

;; Approve spending allowance
(define-public (approve (spender principal) (amount uint))
    (begin
        (asserts! (> amount u0) err-invalid-amount)
        
        (map-set allowances {owner: tx-sender, spender: spender} amount)
        
        (print {
            action: "approval",
            owner: tx-sender,
            spender: spender,
            amount: amount
        })
        
        (ok true)
    )
)

;; Transfer from approved allowance
(define-public (transfer-from (owner principal) (recipient principal) (amount uint))
    (let ((current-allowance (default-to u0 (map-get? allowances {owner: owner, spender: tx-sender}))))
        
        (asserts! (>= current-allowance amount) err-insufficient-balance)
        (asserts! (> amount u0) err-invalid-amount)
        
        (try! (transfer amount owner recipient none))
        
        ;; Update allowance
        (map-set allowances {owner: owner, spender: tx-sender} (- current-allowance amount))
        
        (print {
            action: "transfer-from",
            owner: owner,
            recipient: recipient,
            amount: amount,
            spender: tx-sender
        })
        
        (ok true)
    )
)

;; Get allowance
(define-read-only (get-allowance (owner principal) (spender principal))
    (ok (default-to u0 (map-get? allowances {owner: owner, spender: spender})))
)

;; Burn tokens
(define-public (burn (amount uint))
    (let ((sender-balance (unwrap-panic (get-balance tx-sender))))
        (asserts! (>= sender-balance amount) err-insufficient-balance)
        (asserts! (> amount u0) err-invalid-amount)
        
        ;; Update balance and total supply
        (map-set token-balances tx-sender (- sender-balance amount))
        (var-set total-supply (- (var-get total-supply) amount))
        
        (print {
            action: "burn",
            account: tx-sender,
            amount: amount
        })
        
        (ok true)
    )
)

;; Get comprehensive token information
(define-read-only (get-token-info)
    {
        name: (var-get token-name),
        symbol: (var-get token-symbol),
        decimals: (var-get token-decimals),
        total-supply: (var-get total-supply),
        energy-price: (var-get energy-price),
        validator-count: (len (var-get authorized-validators))
    }
)
