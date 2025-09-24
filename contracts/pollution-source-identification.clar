;; title: pollution-source-identification
;; version: 1.0.0
;; summary: Identify potential pollution sources and trends based on aggregated data
;; description: Provides pattern/trend analysis without external calls, using on-chain stored indices only

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-area (err u201))
(define-constant err-no-data (err u202))

;; data vars
(define-data-var areas-count uint u0)
(define-data-var analyses-count uint u0)

;; data maps

;; Areas of interest configured by the owner or community
(define-map areas
  { area-id: uint }
  {
    name: (string-ascii 48),
    origin-x: int,
    origin-y: int,
    radius: uint,
    notes: (string-ascii 96),
    is-active: bool
  }
)

;; Aggregate metrics for each area and time window (block window)
(define-map area-metrics
  { area-id: uint, window-start: uint }
  {
    avg-pm25: uint,
    avg-pm10: uint,
    avg-ozone: uint,
    avg-no2: uint,
    avg-so2: uint,
    samples: uint
  }
)

;; Analysis records
(define-map analyses
  { analysis-id: uint }
  {
    area-id: uint,
    window-start: uint,
    trend-score: uint, ;; 0-100 scale
    anomaly: bool,
    suspected-source: (string-ascii 48),
    confidence: uint
  }
)

;; public functions

(define-public (register-area (name (string-ascii 48)) (origin-x int) (origin-y int) (radius uint) (notes (string-ascii 96)))
  (let
    (
      (new-id (+ (var-get areas-count) u1))
    )
    (var-set areas-count new-id)
    (map-set areas { area-id: new-id }
      { name: name, origin-x: origin-x, origin-y: origin-y, radius: radius, notes: notes, is-active: true }
    )
    (ok new-id)
  )
)

;; Record aggregated metrics for an area and time window
(define-public (record-area-metrics (area-id uint) (window-start uint) (avg-pm25 uint) (avg-pm10 uint) (avg-ozone uint) (avg-no2 uint) (avg-so2 uint) (samples uint))
  (begin
    (asserts! (is-some (map-get? areas { area-id: area-id })) err-invalid-area)
    (asserts! (> samples u0) err-no-data)
    (map-set area-metrics { area-id: area-id, window-start: window-start }
      { avg-pm25: avg-pm25, avg-pm10: avg-pm10, avg-ozone: avg-ozone, avg-no2: avg-no2, avg-so2: avg-so2, samples: samples }
    )
    (ok true)
  )
)

;; Run a simple trend analysis producing a suspected source label
(define-public (analyze-window (area-id uint) (window-start uint))
  (let
    (
      (metrics (unwrap! (map-get? area-metrics { area-id: area-id, window-start: window-start }) err-no-data))
      (analysis-id (+ (var-get analyses-count) u1))
      (pm25 (get avg-pm25 metrics))
      (pm10 (get avg-pm10 metrics))
      (oz (get avg-ozone metrics))
      (no2 (get avg-no2 metrics))
      (so2 (get avg-so2 metrics))
    )
    (var-set analyses-count analysis-id)
    (let
      (
        (trend-score (calculate-trend-score pm25 pm10 oz no2 so2))
        (anomaly (> pm25 u150))
        (suspected (infer-source pm25 pm10 oz no2 so2))
        (confidence (calculate-confidence metrics))
      )
      (map-set analyses { analysis-id: analysis-id }
        { area-id: area-id, window-start: window-start, trend-score: trend-score, anomaly: anomaly, suspected-source: suspected, confidence: confidence }
      )
      (ok analysis-id)
    )
  )
)

;; read only functions

(define-read-only (get-area (area-id uint))
  (map-get? areas { area-id: area-id })
)

(define-read-only (get-area-metrics (area-id uint) (window-start uint))
  (map-get? area-metrics { area-id: area-id, window-start: window-start })
)

(define-read-only (get-analysis (analysis-id uint))
  (map-get? analyses { analysis-id: analysis-id })
)

;; private functions

(define-private (calculate-trend-score (pm25 uint) (pm10 uint) (oz uint) (no2 uint) (so2 uint))
  ;; Weighted sum normalized to 0-100
  (let
    (
      (w25 (* pm25 u4))
      (w10 (* pm10 u3))
      (wo (* oz u2))
      (wn (* no2 u3))
      (ws (* so2 u2))
      (sum (+ (+ (+ (+ w25 w10) wo) wn) ws))
    )
    (if (<= (/ sum u20) u100) (/ sum u20) u100)
  )
)

(define-private (infer-source (pm25 uint) (pm10 uint) (oz uint) (no2 uint) (so2 uint))
  (if (> no2 u120)
      "traffic"
      (if (> so2 u80)
          "industry"
          (if (> oz u100)
              "photochemical-smog"
              (if (> pm25 u80)
                  "construction-dust"
                  "mixed"))))
)

(define-private (calculate-confidence (metrics { avg-pm25: uint, avg-pm10: uint, avg-ozone: uint, avg-no2: uint, avg-so2: uint, samples: uint }))
  (let
    (
      (samples (get samples metrics))
    )
    (if (> samples u50) u95 (if (> samples u20) u80 u60))
  )
)
