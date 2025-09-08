;; Grid Balancer Smart Contract
;; Manages grid stability through automated supply/demand balancing in the energy trading system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-unauthorized (err u201))
(define-constant err-invalid-amount (err u202))
(define-constant err-grid-unstable (err u203))
(define-constant err-insufficient-reserves (err u204))
(define-constant err-rebalancing-in-progress (err u205))
(define-constant err-emergency-mode-active (err u206))
(define-constant err-invalid-price-adjustment (err u207))
(define-constant err-operation-not-allowed (err u208))

;; Grid stability thresholds
(define-constant max-supply-demand-ratio u150) ;; 150% - maximum acceptable ratio
(define-constant min-supply-demand-ratio u67)  ;; 67% - minimum acceptable ratio (150% inverted)
(define-constant critical-imbalance-threshold u200) ;; 200% - triggers emergency response
(define-constant rebalancing-fee u1000) ;; Fee for rebalancing operations in micro-STX

;; Data Variables
(define-data-var total-energy-supply uint u0)
(define-data-var total-energy-demand uint u0)
(define-data-var current-grid-price uint u1000000) ;; Base price in micro-STX per kWh
(define-data-var price-adjustment-factor uint u100) ;; 100 = 1.00x (no adjustment)
(define-data-var emergency-mode bool false)
(define-data-var rebalancing-active bool false)
(define-data-var last-rebalancing-block uint u0)
(define-data-var grid-operators (list 5 principal) (list))
(define-data-var emergency-reserves uint u0)

;; Data Maps
(define-map supply-records 
    {timestamp: uint}
    {
        total-supply: uint,
        total-demand: uint,
        price-factor: uint,
        stability-score: uint
    }
)

(define-map demand-forecasts
    {hour: uint}
    {
        predicted-demand: uint,
        actual-demand: uint,
        accuracy-score: uint
    }
)

(define-map grid-participants principal {
    supply-contribution: uint,
    demand-consumption: uint,
    stability-score: uint,
    last-activity: uint,
    penalty-points: uint
})

(define-map rebalancing-actions
    {action-id: uint}
    {
        action-type: (string-ascii 50),
        amount: uint,
        price-impact: uint,
        timestamp: uint,
        operator: principal
    }
)

(define-map price-history
    {block: uint}
    {
        base-price: uint,
        adjustment-factor: uint,
        supply-demand-ratio: uint
    }
)

;; Private Functions
(define-private (is-grid-operator (operator principal))
    (is-some (index-of (var-get grid-operators) operator))
)

(define-private (calculate-supply-demand-ratio)
    (let ((supply (var-get total-energy-supply))
          (demand (var-get total-energy-demand)))
        (if (is-eq demand u0)
            u100 ;; Return 100% if no demand
            (/ (* supply u100) demand))
    )
)

(define-private (calculate-stability-score)
    (let ((ratio (calculate-supply-demand-ratio)))
        (if (and (>= ratio min-supply-demand-ratio) (<= ratio max-supply-demand-ratio))
            u100
            (if (or (> ratio max-supply-demand-ratio) (< ratio min-supply-demand-ratio))
                u75
                (if (or (> ratio critical-imbalance-threshold) (< ratio (/ u10000 critical-imbalance-threshold)))
                    u25
                    u50
                )
            )
        )
    )
)

(define-private (calculate-price-adjustment)
    (let ((ratio (calculate-supply-demand-ratio)))
        (if (> ratio max-supply-demand-ratio)
            u80  ;; Reduce prices when oversupply
            (if (< ratio min-supply-demand-ratio)
                u125 ;; Increase prices when demand exceeds supply
                u100 ;; Normal pricing
            )
        )
    )
)

(define-private (is-grid-stable)
    (let ((ratio (calculate-supply-demand-ratio)))
        (and (>= ratio min-supply-demand-ratio)
             (<= ratio max-supply-demand-ratio)
             (not (var-get emergency-mode)))
    )
)

;; Read-only functions
(define-read-only (get-grid-status)
    {
        total-supply: (var-get total-energy-supply),
        total-demand: (var-get total-energy-demand),
        supply-demand-ratio: (calculate-supply-demand-ratio),
        stability-score: (calculate-stability-score),
        current-price: (get-current-grid-price),
        emergency-mode: (var-get emergency-mode),
        rebalancing-active: (var-get rebalancing-active)
    }
)

(define-read-only (get-current-grid-price)
    (/ (* (var-get current-grid-price) (var-get price-adjustment-factor)) u100)
)

(define-read-only (get-participant-info (participant principal))
    (map-get? grid-participants participant)
)

(define-read-only (get-supply-record (timestamp uint))
    (map-get? supply-records {timestamp: timestamp})
)

(define-read-only (get-demand-forecast (hour uint))
    (map-get? demand-forecasts {hour: hour})
)

(define-read-only (get-price-history (block uint))
    (map-get? price-history {block: block-height})
)

(define-read-only (is-rebalancing-needed)
    (let ((ratio (calculate-supply-demand-ratio)))
        (or (> ratio max-supply-demand-ratio)
            (< ratio min-supply-demand-ratio))
    )
)

(define-read-only (get-emergency-reserves)
    (var-get emergency-reserves)
)

;; Public functions

;; Update energy supply data
(define-public (update-energy-supply (new-supply uint))
    (begin
        (asserts! (or (is-grid-operator tx-sender) (is-eq tx-sender contract-owner)) err-unauthorized)
        (asserts! (>= new-supply u0) err-invalid-amount)
        
        (var-set total-energy-supply new-supply)
        
        ;; Record supply data
        (map-set supply-records {timestamp: block-height}
            {
                total-supply: new-supply,
                total-demand: (var-get total-energy-demand),
                price-factor: (var-get price-adjustment-factor),
                stability-score: (calculate-stability-score)
            }
        )
        
        ;; Check if rebalancing is needed
        (if (is-rebalancing-needed)
            (begin
                (print {action: "rebalancing-needed", supply: new-supply})
                (ok true))
            (ok true))
    )
)

;; Update energy demand data
(define-public (update-energy-demand (new-demand uint))
    (begin
        (asserts! (or (is-grid-operator tx-sender) (is-eq tx-sender contract-owner)) err-unauthorized)
        (asserts! (>= new-demand u0) err-invalid-amount)
        
        (var-set total-energy-demand new-demand)
        
        ;; Update participant data if applicable
        (match (get-participant-info tx-sender)
            participant-info (map-set grid-participants tx-sender
                (merge participant-info {
                    demand-consumption: new-demand,
                    last-activity: block-height
                }))
            ;; Initialize new participant
            (map-set grid-participants tx-sender {
                supply-contribution: u0,
                demand-consumption: new-demand,
                stability-score: u100,
                last-activity: block-height,
                penalty-points: u0
            })
        )
        
        (print {action: "demand-updated", demand: new-demand})
        (ok true)
    )
)

;; Trigger automatic grid rebalancing
(define-public (trigger-rebalancing)
    (let ((ratio (calculate-supply-demand-ratio))
          (action-id (+ block-height u1)))
        
        (asserts! (is-grid-operator tx-sender) err-unauthorized)
        (asserts! (not (var-get rebalancing-active)) err-rebalancing-in-progress)
        (asserts! (is-rebalancing-needed) err-operation-not-allowed)
        
        ;; Activate rebalancing
        (var-set rebalancing-active true)
        (var-set last-rebalancing-block block-height)
        
        ;; Calculate and apply price adjustments
        (let ((new-adjustment (calculate-price-adjustment)))
            (var-set price-adjustment-factor new-adjustment)
            
            ;; Record the rebalancing action
            (map-set rebalancing-actions {action-id: action-id}
                {
                    action-type: "automatic-rebalancing",
                    amount: (if (> (var-get total-energy-supply) (var-get total-energy-demand))
                             (- (var-get total-energy-supply) (var-get total-energy-demand))
                             (- (var-get total-energy-demand) (var-get total-energy-supply))),
                    price-impact: new-adjustment,
                    timestamp: block-height,
                    operator: tx-sender
                }
            )
            
            (print {
                action: "rebalancing-triggered",
                ratio: ratio,
                price-adjustment: new-adjustment,
                operator: tx-sender
            })
            
            ;; Deactivate rebalancing
            (var-set rebalancing-active false)
            (ok action-id)
        )
    )
)

;; Manual price adjustment for emergency situations
(define-public (emergency-price-adjustment (new-factor uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (and (>= new-factor u50) (<= new-factor u200)) err-invalid-price-adjustment)
        
        (var-set price-adjustment-factor new-factor)
        (var-set emergency-mode true)
        
        ;; Record price history
        (map-set price-history {block: block-height}
            {
                base-price: (var-get current-grid-price),
                adjustment-factor: new-factor,
                supply-demand-ratio: (calculate-supply-demand-ratio)
            }
        )
        
        (print {
            action: "emergency-price-adjustment",
            new-factor: new-factor,
            timestamp: block-height
        })
        
        (ok true)
    )
)

;; Set base grid price
(define-public (set-base-grid-price (new-price uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> new-price u0) err-invalid-amount)
        
        (var-set current-grid-price new-price)
        
        (print {action: "base-price-updated", new-price: new-price})
        (ok true)
    )
)

;; Add grid operator
(define-public (add-grid-operator (operator principal))
    (let ((current-operators (var-get grid-operators)))
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (< (len current-operators) u5) err-invalid-amount)
        
        (var-set grid-operators (unwrap-panic (as-max-len? (append current-operators operator) u5)))
        
        (print {action: "operator-added", operator: operator})
        (ok true)
    )
)

;; Emergency response for critical grid situations
(define-public (emergency-response (response-type (string-ascii 50)))
    (let ((ratio (calculate-supply-demand-ratio)))
        (asserts! (or (is-eq tx-sender contract-owner) (is-grid-operator tx-sender)) err-unauthorized)
        (asserts! (or (> ratio critical-imbalance-threshold) 
                      (< ratio (/ u10000 critical-imbalance-threshold))) err-grid-unstable)
        
        (var-set emergency-mode true)
        (var-set rebalancing-active true)
        
        ;; Emergency price adjustment based on response type
        (let ((emergency-factor (if (is-eq response-type "load-shedding") u150 u75)))
            (var-set price-adjustment-factor emergency-factor)
            
            (print {
                action: "emergency-response-activated",
                response-type: response-type,
                ratio: ratio,
                price-factor: emergency-factor
            })
            
            (ok true)
        )
    )
)

;; Deactivate emergency mode
(define-public (deactivate-emergency-mode)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-grid-stable) err-grid-unstable)
        
        (var-set emergency-mode false)
        (var-set rebalancing-active false)
        (var-set price-adjustment-factor u100) ;; Reset to normal pricing
        
        (print {action: "emergency-mode-deactivated", timestamp: block-height})
        (ok true)
    )
)

;; Forecast demand for planning purposes
(define-public (submit-demand-forecast (hour uint) (predicted-demand uint))
    (begin
        (asserts! (or (is-grid-operator tx-sender) (is-eq tx-sender contract-owner)) err-unauthorized)
        (asserts! (> predicted-demand u0) err-invalid-amount)
        
        (map-set demand-forecasts {hour: hour}
            {
                predicted-demand: predicted-demand,
                actual-demand: u0,
                accuracy-score: u0
            }
        )
        
        (print {action: "demand-forecast-submitted", hour: hour, prediction: predicted-demand})
        (ok true)
    )
)

;; Update actual demand to calculate forecast accuracy
(define-public (update-actual-demand (hour uint) (actual-demand uint))
    (let ((forecast (unwrap! (get-demand-forecast hour) err-invalid-amount)))
        (asserts! (is-grid-operator tx-sender) err-unauthorized)
        
        (let ((predicted (get predicted-demand forecast))
              (accuracy (if (> predicted actual-demand)
                           (/ (* (- predicted actual-demand) u100) predicted)
                           (/ (* (- actual-demand predicted) u100) actual-demand))))
            
            (map-set demand-forecasts {hour: hour}
                (merge forecast {
                    actual-demand: actual-demand,
                    accuracy-score: (- u100 accuracy)
                })
            )
            
            (ok true)
        )
    )
)

;; Add emergency reserves
(define-public (add-emergency-reserves (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> amount u0) err-invalid-amount)
        
        (var-set emergency-reserves (+ (var-get emergency-reserves) amount))
        
        (print {action: "reserves-added", amount: amount, total: (var-get emergency-reserves)})
        (ok true)
    )
)

;; Use emergency reserves during critical situations
(define-public (deploy-emergency-reserves (amount uint))
    (begin
        (asserts! (is-grid-operator tx-sender) err-unauthorized)
        (asserts! (var-get emergency-mode) err-emergency-mode-active)
        (asserts! (>= (var-get emergency-reserves) amount) err-insufficient-reserves)
        
        (var-set emergency-reserves (- (var-get emergency-reserves) amount))
        (var-set total-energy-supply (+ (var-get total-energy-supply) amount))
        
        (print {
            action: "emergency-reserves-deployed",
            amount: amount,
            remaining-reserves: (var-get emergency-reserves)
        })
        
        (ok true)
    )
)

;; Simplified batch update supply and demand
(define-public (batch-update-grid-data (supply uint) (demand uint))
    (begin
        (asserts! (or (is-grid-operator tx-sender) (is-eq tx-sender contract-owner)) err-unauthorized)
        
        ;; Update supply and demand directly
        (var-set total-energy-supply supply)
        (var-set total-energy-demand demand)
        
        ;; Record the update
        (map-set supply-records {timestamp: block-height}
            {
                total-supply: supply,
                total-demand: demand,
                price-factor: (var-get price-adjustment-factor),
                stability-score: (calculate-stability-score)
            }
        )
        
        (print {action: "batch-update", supply: supply, demand: demand})
        (ok true)
    )
)

;; Get comprehensive grid analytics
(define-read-only (get-grid-analytics)
    (let ((ratio (calculate-supply-demand-ratio))
          (stability (calculate-stability-score)))
        {
            supply-demand-ratio: ratio,
            stability-score: stability,
            current-price: (get-current-grid-price),
            price-adjustment-factor: (var-get price-adjustment-factor),
            emergency-mode: (var-get emergency-mode),
            emergency-reserves: (var-get emergency-reserves),
            last-rebalancing: (var-get last-rebalancing-block),
            grid-health: (if (is-grid-stable) "healthy" "requires-attention")
        }
    )
)

;; Helper function to calculate grid efficiency
(define-read-only (calculate-grid-efficiency)
    (let ((supply (var-get total-energy-supply))
          (demand (var-get total-energy-demand))
          (ratio (calculate-supply-demand-ratio)))
        (if (is-eq supply u0)
            u0
            (if (>= ratio u100)
                (let ((efficiency (/ (* demand u100) supply)))
                    (if (<= efficiency u100) efficiency u100)
                )
                ratio
            )
        )
    )
)

;; Historical data retrieval
(define-read-only (get-grid-history (start-block uint) (end-block uint))
    (let ((current-block block-height))
        {
            start: start-block,
            end: end-block,
            current-status: (get-grid-status),
            efficiency: (calculate-grid-efficiency)
        }
    )
)
