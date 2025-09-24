;; title: health-impact-calculator
;; version: 1.0.0
;; summary: Calculate health risks and AQI based on pollution data
;; description: Real-time health assessment with personalized recommendations and alerts

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-invalid-data (err u301))
(define-constant err-invalid-profile (err u302))
(define-constant err-profile-exists (err u303))

;; AQI calculation constants
(define-constant aqi-good u50)
(define-constant aqi-moderate u100)
(define-constant aqi-unhealthy-sensitive u150)
(define-constant aqi-unhealthy u200)
(define-constant aqi-very-unhealthy u300)

;; Health risk levels
(define-constant risk-low u1)
(define-constant risk-moderate u2)
(define-constant risk-high u3)
(define-constant risk-very-high u4)

;; data vars
(define-data-var profiles-count uint u0)
(define-data-var assessments-count uint u0)

;; data maps

;; User health profiles for personalized recommendations
(define-map health-profiles
  { user: principal }
  {
    age-group: uint, ;; 1=child, 2=adult, 3=elderly
    has-asthma: bool,
    has-heart-disease: bool,
    has-copd: bool,
    is-pregnant: bool,
    activity-level: uint, ;; 1=low, 2=moderate, 3=high
    alert-threshold: uint ;; personalized AQI threshold
  }
)

;; Health assessments based on air quality data
(define-map health-assessments
  { assessment-id: uint }
  {
    user: (optional principal),
    pm25: uint,
    pm10: uint,
    ozone: uint,
    no2: uint,
    so2: uint,
    calculated-aqi: uint,
    health-risk: uint,
    recommendations: (string-ascii 256),
    timestamp: uint
  }
)

;; AQI breakpoints for PM2.5 (simplified)
(define-map pm25-breakpoints
  { range: uint }
  {
    conc-low: uint,
    conc-high: uint,
    aqi-low: uint,
    aqi-high: uint
  }
)

;; Alert history
(define-map alerts
  { alert-id: uint }
  {
    user: principal,
    alert-type: (string-ascii 32),
    severity: uint,
    message: (string-ascii 256),
    timestamp: uint
  }
)

;; Initialize AQI breakpoints
(map-set pm25-breakpoints { range: u1 } { conc-low: u0, conc-high: u12, aqi-low: u0, aqi-high: u50 })
(map-set pm25-breakpoints { range: u2 } { conc-low: u12, conc-high: u35, aqi-low: u51, aqi-high: u100 })
(map-set pm25-breakpoints { range: u3 } { conc-low: u35, conc-high: u55, aqi-low: u101, aqi-high: u150 })
(map-set pm25-breakpoints { range: u4 } { conc-low: u55, conc-high: u150, aqi-low: u151, aqi-high: u200 })
(map-set pm25-breakpoints { range: u5 } { conc-low: u150, conc-high: u250, aqi-low: u201, aqi-high: u300 })

;; public functions

;; Create user health profile
(define-public (create-health-profile 
    (age-group uint)
    (has-asthma bool)
    (has-heart-disease bool)
    (has-copd bool)
    (is-pregnant bool)
    (activity-level uint)
  )
  (begin
    (asserts! (is-none (map-get? health-profiles { user: tx-sender })) err-profile-exists)
    (asserts! (and (<= age-group u3) (>= age-group u1)) err-invalid-data)
    (asserts! (and (<= activity-level u3) (>= activity-level u1)) err-invalid-data)
    
    (let
      (
        (threshold (calculate-personal-threshold age-group has-asthma has-heart-disease has-copd is-pregnant activity-level))
      )
      (map-set health-profiles { user: tx-sender }
        {
          age-group: age-group,
          has-asthma: has-asthma,
          has-heart-disease: has-heart-disease,
          has-copd: has-copd,
          is-pregnant: is-pregnant,
          activity-level: activity-level,
          alert-threshold: threshold
        }
      )
      (var-set profiles-count (+ (var-get profiles-count) u1))
      (ok true)
    )
  )
)

;; Calculate health assessment
(define-public (calculate-health-impact
    (pm25 uint)
    (pm10 uint)
    (ozone uint)
    (no2 uint)
    (so2 uint)
  )
  (let
    (
      (assessment-id (+ (var-get assessments-count) u1))
      (calculated-aqi (calculate-aqi pm25 pm10 ozone no2 so2))
      (health-risk (determine-health-risk calculated-aqi))
      (recommendations (generate-recommendations calculated-aqi health-risk tx-sender))
    )
    (var-set assessments-count assessment-id)
    
    (map-set health-assessments { assessment-id: assessment-id }
      {
        user: (some tx-sender),
        pm25: pm25,
        pm10: pm10,
        ozone: ozone,
        no2: no2,
        so2: so2,
        calculated-aqi: calculated-aqi,
        health-risk: health-risk,
        recommendations: recommendations,
        timestamp: stacks-block-height
      }
    )
    
    ;; Check if alert is needed
    (let
      (
        (profile (map-get? health-profiles { user: tx-sender }))
      )
      (match profile
        user-profile
          (if (>= calculated-aqi (get alert-threshold user-profile))
              (is-ok (trigger-health-alert tx-sender calculated-aqi health-risk))
              false
          )
        false
      )
    )
    
    (ok { assessment-id: assessment-id, aqi: calculated-aqi, risk: health-risk })
  )
)

;; Trigger health alert
(define-public (trigger-health-alert (user principal) (aqi uint) (risk uint))
  (let
    (
      (alert-id (+ (var-get assessments-count) u1000)) ;; Simple ID generation
      (alert-type (if (>= risk risk-very-high) "emergency" "warning"))
      (message (if (>= risk risk-very-high) 
                   "Very high pollution! Avoid outdoor activities."
                   "High pollution levels detected. Consider limiting outdoor exposure."))
    )
    (map-set alerts { alert-id: alert-id }
      {
        user: user,
        alert-type: alert-type,
        severity: risk,
        message: message,
        timestamp: stacks-block-height
      }
    )
    (ok alert-id)
  )
)

;; read only functions

;; Get user health profile
(define-read-only (get-health-profile (user principal))
  (map-get? health-profiles { user: user })
)

;; Get health assessment
(define-read-only (get-health-assessment (assessment-id uint))
  (map-get? health-assessments { assessment-id: assessment-id })
)

;; Get alert
(define-read-only (get-alert (alert-id uint))
  (map-get? alerts { alert-id: alert-id })
)

;; Calculate AQI for display
(define-read-only (get-aqi (pm25 uint) (pm10 uint) (ozone uint) (no2 uint) (so2 uint))
  (calculate-aqi pm25 pm10 ozone no2 so2)
)

;; Get health recommendation without storing
(define-read-only (get-recommendation (aqi uint) (user principal))
  (let
    (
      (risk (determine-health-risk aqi))
    )
    (generate-recommendations aqi risk user)
  )
)

;; private functions

;; Calculate AQI from pollutant concentrations
(define-private (calculate-aqi (pm25 uint) (pm10 uint) (ozone uint) (no2 uint) (so2 uint))
  ;; Simplified AQI calculation focusing on PM2.5
  (let
    (
      (pm25-aqi (calculate-pm25-aqi pm25))
      ;; Could add calculations for other pollutants
      ;; For simplicity, using PM2.5 as primary indicator
    )
    pm25-aqi
  )
)

;; Calculate PM2.5 AQI using breakpoint method
(define-private (calculate-pm25-aqi (concentration uint))
  (let
    (
      (range (determine-pm25-range concentration))
      (breakpoint (unwrap-panic (map-get? pm25-breakpoints { range: range })))
      (c-low (get conc-low breakpoint))
      (c-high (get conc-high breakpoint))
      (aqi-low (get aqi-low breakpoint))
      (aqi-high (get aqi-high breakpoint))
    )
    (if (is-eq concentration c-low)
        aqi-low
        (+ aqi-low (/ (* (- aqi-high aqi-low) (- concentration c-low)) (- c-high c-low)))
    )
  )
)

;; Determine which PM2.5 range the concentration falls into
(define-private (determine-pm25-range (concentration uint))
  (if (<= concentration u12)
      u1
      (if (<= concentration u35)
          u2
          (if (<= concentration u55)
              u3
              (if (<= concentration u150)
                  u4
                  u5))))
)

;; Determine health risk level from AQI
(define-private (determine-health-risk (aqi uint))
  (if (<= aqi aqi-good)
      risk-low
      (if (<= aqi aqi-moderate)
          risk-moderate
          (if (<= aqi aqi-unhealthy-sensitive)
              risk-high
              risk-very-high)))
)

;; Generate personalized recommendations
(define-private (generate-recommendations (aqi uint) (risk uint) (user principal))
  (let
    (
      (profile (map-get? health-profiles { user: user }))
    )
    (match profile
      user-profile
        (if (>= risk risk-high)
            (if (or (get has-asthma user-profile) (get has-heart-disease user-profile))
                "Stay indoors. Use air purifier. Avoid all outdoor activities."
                "Limit outdoor activities. Wear N95 mask if going outside.")
            (if (>= risk risk-moderate)
                "Reduce prolonged outdoor exertion. Consider postponing outdoor activities."
                "Air quality is acceptable for most people."))
      ;; Default recommendations for users without profiles
      (if (>= risk risk-high)
          "Limit outdoor activities. Consider wearing a mask."
          (if (>= risk risk-moderate)
              "Moderate air quality. Sensitive individuals should limit outdoor exposure."
              "Good air quality for outdoor activities."))
    )
  )
)

;; Calculate personalized alert threshold
(define-private (calculate-personal-threshold (age-group uint) (has-asthma bool) (has-heart-disease bool) (has-copd bool) (is-pregnant bool) (activity-level uint))
  (let
    (
      (base-threshold aqi-unhealthy-sensitive)
      ;; Adjust threshold based on health conditions
      (adjusted (if (or has-asthma has-heart-disease has-copd is-pregnant)
                    (- base-threshold u50) ;; More sensitive individuals get alerts earlier
                    base-threshold))
      ;; Adjust based on age
      (age-adjusted (if (or (is-eq age-group u1) (is-eq age-group u3)) ;; children or elderly
                        (- adjusted u25)
                        adjusted))
    )
    (if (>= age-adjusted u75) age-adjusted u75) ;; Minimum threshold of 75 AQI
  )
)

