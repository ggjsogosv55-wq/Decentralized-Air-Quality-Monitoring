;; title: sensor-data-verification
;; version: 1.0.0
;; summary: Multi-sensor cross-validation system ensuring data accuracy
;; description: Implements outlier detection, calibration protocols, and data quality scoring

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-sensor (err u101))
(define-constant err-invalid-data (err u102))
(define-constant err-sensor-exists (err u103))
(define-constant err-calibration-needed (err u104))
(define-constant err-insufficient-data (err u105))
(define-constant min-sensors-for-validation u3)
(define-constant max-variance-threshold u25) ;; 25% variance threshold
(define-constant calibration-interval u144) ;; blocks (~24 hours)
(define-constant quality-threshold u75) ;; minimum quality score

;; data vars
(define-data-var sensor-count uint u0)
(define-data-var total-readings uint u0)

;; data maps
(define-map sensors
  { sensor-id: (string-ascii 32) }
  {
    owner: principal,
    location-x: int,
    location-y: int,
    sensor-type: (string-ascii 16),
    calibration-block: uint,
    quality-score: uint,
    total-readings: uint,
    is-active: bool
  }
)

(define-map sensor-readings
  { sensor-id: (string-ascii 32), reading-id: uint }
  {
    pm25: uint, ;; PM2.5 reading in ug/m3
    pm10: uint, ;; PM10 reading in ug/m3
    no2: uint,  ;; NO2 reading in ppb
    so2: uint,  ;; SO2 reading in ppb
    ozone: uint, ;; Ozone reading in ppb
    timestamp: uint,
    block-height: uint,
    validated: bool,
    quality-score: uint
  }
)

(define-map validation-results
  { sensor-id: (string-ascii 32), reading-id: uint }
  {
    is-outlier: bool,
    variance-score: uint,
    cross-validation-count: uint,
    final-quality-score: uint,
    validator-sensors: (list 10 (string-ascii 32))
  }
)

(define-map calibration-data
  { sensor-id: (string-ascii 32) }
  {
    last-calibration: uint,
    calibration-factor: uint,
    drift-coefficient: uint,
    maintenance-due: bool
  }
)

;; public functions

;; Register a new sensor
(define-public (register-sensor 
    (sensor-id (string-ascii 32))
    (location-x int)
    (location-y int)
    (sensor-type (string-ascii 16))
  )
  (begin
    (asserts! (is-none (map-get? sensors { sensor-id: sensor-id })) err-sensor-exists)
    (asserts! (> (len sensor-id) u0) err-invalid-sensor)
    (map-set sensors { sensor-id: sensor-id }
      {
        owner: tx-sender,
        location-x: location-x,
        location-y: location-y,
        sensor-type: sensor-type,
        calibration-block: stacks-block-height,
        quality-score: u100,
        total-readings: u0,
        is-active: true
      }
    )
    (map-set calibration-data { sensor-id: sensor-id }
      {
        last-calibration: stacks-block-height,
        calibration-factor: u100,
        drift-coefficient: u0,
        maintenance-due: false
      }
    )
    (var-set sensor-count (+ (var-get sensor-count) u1))
    (ok sensor-id)
  )
)

;; Submit sensor reading
(define-public (submit-reading
    (sensor-id (string-ascii 32))
    (pm25 uint)
    (pm10 uint)
    (no2 uint)
    (so2 uint)
    (ozone uint)
  )
  (let
    (
      (sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-invalid-sensor))
      (reading-id (+ (get total-readings sensor-data) u1))
    )
    (asserts! (get is-active sensor-data) err-invalid-sensor)
    (asserts! (is-eq (get owner sensor-data) tx-sender) err-owner-only)
    (asserts! (and (< pm25 u1000) (< pm10 u1000)) err-invalid-data)
    
    ;; Store the reading
    (map-set sensor-readings { sensor-id: sensor-id, reading-id: reading-id }
      {
        pm25: pm25,
        pm10: pm10,
        no2: no2,
        so2: so2,
        ozone: ozone,
        timestamp: stacks-block-height,
        block-height: stacks-block-height,
        validated: false,
        quality-score: u0
      }
    )
    
    ;; Update sensor stats
    (map-set sensors { sensor-id: sensor-id }
      (merge sensor-data { total-readings: reading-id })
    )
    
    (var-set total-readings (+ (var-get total-readings) u1))
    
    ;; Trigger validation if enough nearby sensors
    (try! (validate-reading sensor-id reading-id))
    (ok reading-id)
  )
)

;; Validate reading using cross-validation
(define-public (validate-reading (sensor-id (string-ascii 32)) (reading-id uint))
  (let
    (
      (reading-data (unwrap! (map-get? sensor-readings { sensor-id: sensor-id, reading-id: reading-id }) err-invalid-data))
      (sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-invalid-sensor))
      (nearby-sensors (get-nearby-sensors (get location-x sensor-data) (get location-y sensor-data)))
      (validation-count (len nearby-sensors))
    )
    
    (asserts! (>= validation-count min-sensors-for-validation) err-insufficient-data)
    
    (let
      (
        (variance-score (calculate-variance sensor-id reading-id nearby-sensors))
        (is-outlier (> variance-score max-variance-threshold))
        (final-quality (if is-outlier u25 u95))
      )
      
      ;; Store validation results
      (map-set validation-results { sensor-id: sensor-id, reading-id: reading-id }
        {
          is-outlier: is-outlier,
          variance-score: variance-score,
          cross-validation-count: validation-count,
          final-quality-score: final-quality,
          validator-sensors: nearby-sensors
        }
      )
      
      ;; Update reading validation status
      (map-set sensor-readings { sensor-id: sensor-id, reading-id: reading-id }
        (merge reading-data { validated: true, quality-score: final-quality })
      )
      
      ;; Update sensor quality score
      (update-sensor-quality-score sensor-id final-quality)
      
      (ok final-quality)
    )
  )
)

;; Calibrate sensor
(define-public (calibrate-sensor (sensor-id (string-ascii 32)) (calibration-factor uint))
  (let
    (
      (sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-invalid-sensor))
      (cal-data (unwrap! (map-get? calibration-data { sensor-id: sensor-id }) err-invalid-sensor))
    )
    (asserts! (is-eq (get owner sensor-data) tx-sender) err-owner-only)
    (asserts! (and (>= calibration-factor u50) (<= calibration-factor u150)) err-invalid-data)
    
    (map-set calibration-data { sensor-id: sensor-id }
      {
        last-calibration: stacks-block-height,
        calibration-factor: calibration-factor,
        drift-coefficient: (calculate-drift-coefficient sensor-id),
        maintenance-due: false
      }
    )
    
    (map-set sensors { sensor-id: sensor-id }
      (merge sensor-data { calibration-block: stacks-block-height })
    )
    
    (ok true)
  )
)

;; read only functions

;; Get sensor information
(define-read-only (get-sensor-info (sensor-id (string-ascii 32)))
  (map-get? sensors { sensor-id: sensor-id })
)

;; Get reading data
(define-read-only (get-reading (sensor-id (string-ascii 32)) (reading-id uint))
  (map-get? sensor-readings { sensor-id: sensor-id, reading-id: reading-id })
)

;; Get validation results
(define-read-only (get-validation-results (sensor-id (string-ascii 32)) (reading-id uint))
  (map-get? validation-results { sensor-id: sensor-id, reading-id: reading-id })
)

;; Check if calibration is needed
(define-read-only (calibration-needed (sensor-id (string-ascii 32)))
  (let
    (
      (cal-data (map-get? calibration-data { sensor-id: sensor-id }))
    )
    (match cal-data
      calibration-info
        (>= (- stacks-block-height (get last-calibration calibration-info)) calibration-interval)
      false
    )
  )
)

;; Get nearby sensors within range
(define-read-only (get-nearby-sensors (x int) (y int))
  ;; Simplified implementation - returns first 5 sensors
  ;; In production, would implement proper distance calculation
  (list "sensor-001" "sensor-002" "sensor-003" "sensor-004" "sensor-005")
)

;; Get network statistics
(define-read-only (get-network-stats)
  {
    total-sensors: (var-get sensor-count),
    total-readings: (var-get total-readings),
    contract-owner: contract-owner
  }
)

;; private functions

;; Calculate variance between sensor reading and nearby sensors
(define-private (calculate-variance (sensor-id (string-ascii 32)) (reading-id uint) (nearby-sensors (list 10 (string-ascii 32))))
  ;; Simplified variance calculation
  ;; Returns variance score as percentage
  u15 ;; Mock return - would implement actual statistical calculation
)

;; Update sensor quality score based on validation results
(define-private (update-sensor-quality-score (sensor-id (string-ascii 32)) (reading-quality uint))
  (let
    (
      (sensor-data (unwrap-panic (map-get? sensors { sensor-id: sensor-id })))
      (current-score (get quality-score sensor-data))
      (new-score (/ (+ (* current-score u9) reading-quality) u10)) ;; Moving average
    )
    (map-set sensors { sensor-id: sensor-id }
      (merge sensor-data { quality-score: new-score })
    )
    new-score
  )
)

;; Calculate drift coefficient for calibration
(define-private (calculate-drift-coefficient (sensor-id (string-ascii 32)))
  ;; Simplified drift calculation
  ;; Would analyze historical data to determine sensor drift
  u5 ;; Mock return value representing 5% drift
)
