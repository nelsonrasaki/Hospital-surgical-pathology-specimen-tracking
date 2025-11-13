;; surgical-specimen-tracker
;; Track specimen custody, coordinate transport, verify labeling, maintain integrity, and ensure accurate pathology diagnosis

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-SPECIMEN-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-REGISTERED (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-INTEGRITY-BREACH (err u104))
(define-constant ERR-HANDLER-NOT-AUTHORIZED (err u105))
(define-constant ERR-INVALID-TEMPERATURE (err u106))
(define-constant ERR-TRANSPORT-FAILED (err u107))

;; Status constants
(define-constant STATUS-COLLECTED u1)
(define-constant STATUS-IN-TRANSIT u2)
(define-constant STATUS-RECEIVED u3)
(define-constant STATUS-PROCESSING u4)
(define-constant STATUS-COMPLETED u5)
(define-constant STATUS-FLAGGED u6)

;; Data Variables
(define-data-var specimen-counter uint u0)
(define-data-var custody-transfer-counter uint u0)
(define-data-var integrity-check-counter uint u0)
(define-data-var flagged-issue-counter uint u0)

;; Data Maps
(define-map specimens
  uint
  {
    patient-id: (string-ascii 50),
    case-number: (string-ascii 50),
    specimen-type: (string-ascii 100),
    collection-location: (string-ascii 100),
    collection-timestamp: uint,
    current-custodian: principal,
    current-location: (string-ascii 100),
    status: uint,
    is-flagged: bool
  }
)

(define-map custody-chain
  { specimen-id: uint, transfer-id: uint }
  {
    from-custodian: principal,
    to-custodian: principal,
    transfer-timestamp: uint,
    transfer-location: (string-ascii 100),
    notes: (string-ascii 200)
  }
)

(define-map transport-logs
  { specimen-id: uint, timestamp: uint }
  {
    location: (string-ascii 100),
    status: uint,
    handler: principal,
    notes: (string-ascii 200)
  }
)

(define-map integrity-checks
  uint
  {
    specimen-id: uint,
    check-timestamp: uint,
    temperature: int,
    container-intact: bool,
    label-verified: bool,
    checked-by: principal,
    notes: (string-ascii 200)
  }
)

(define-map authorized-handlers
  principal
  {
    name: (string-ascii 100),
    facility: (string-ascii 100),
    role: (string-ascii 50),
    is-active: bool
  }
)

(define-map flagged-issues
  uint
  {
    specimen-id: uint,
    issue-type: (string-ascii 100),
    description: (string-ascii 300),
    reported-by: principal,
    report-timestamp: uint,
    is-resolved: bool
  }
)

(define-map specimen-labels
  uint
  {
    barcode: (string-ascii 50),
    verification-count: uint,
    last-verified: uint,
    verified-by: principal
  }
)

;; Private Functions
(define-private (is-authorized-handler (handler principal))
  (match (map-get? authorized-handlers handler)
    handler-data (get is-active handler-data)
    false
  )
)

(define-private (is-valid-temperature (temp int))
  (and (>= temp -80) (<= temp 37))
)

;; Public Functions

;; Initialize contract owner as authorized handler
(map-set authorized-handlers CONTRACT-OWNER {
  name: "System Administrator",
  facility: "Primary Hospital",
  role: "Administrator",
  is-active: true
})

;; Register new specimen
(define-public (register-specimen 
    (patient-id (string-ascii 50))
    (case-number (string-ascii 50))
    (specimen-type (string-ascii 100))
    (collection-location (string-ascii 100))
    (barcode (string-ascii 50)))
  (let
    (
      (specimen-id (+ (var-get specimen-counter) u1))
      (current-time (unwrap-panic (get-block-info? time u0)))
    )
    (asserts! (is-authorized-handler tx-sender) ERR-HANDLER-NOT-AUTHORIZED)
    
    (map-set specimens specimen-id {
      patient-id: patient-id,
      case-number: case-number,
      specimen-type: specimen-type,
      collection-location: collection-location,
      collection-timestamp: current-time,
      current-custodian: tx-sender,
      current-location: collection-location,
      status: STATUS-COLLECTED,
      is-flagged: false
    })
    
    (map-set specimen-labels specimen-id {
      barcode: barcode,
      verification-count: u0,
      last-verified: u0,
      verified-by: tx-sender
    })
    
    (var-set specimen-counter specimen-id)
    (ok specimen-id)
  )
)

;; Transfer custody
(define-public (transfer-custody
    (specimen-id uint)
    (to-custodian principal)
    (transfer-location (string-ascii 100))
    (notes (string-ascii 200)))
  (let
    (
      (transfer-id (+ (var-get custody-transfer-counter) u1))
      (current-time (unwrap-panic (get-block-info? time u0)))
    )
    (asserts! (is-authorized-handler tx-sender) ERR-HANDLER-NOT-AUTHORIZED)
    (asserts! (is-authorized-handler to-custodian) ERR-HANDLER-NOT-AUTHORIZED)
    
    (match (map-get? specimens specimen-id)
      specimen-data
        (begin
          (asserts! (is-eq (get current-custodian specimen-data) tx-sender) ERR-NOT-AUTHORIZED)
          
          (map-set custody-chain { specimen-id: specimen-id, transfer-id: transfer-id } {
            from-custodian: tx-sender,
            to-custodian: to-custodian,
            transfer-timestamp: current-time,
            transfer-location: transfer-location,
            notes: notes
          })
          
          (map-set specimens specimen-id
            (merge specimen-data {
              current-custodian: to-custodian,
              current-location: transfer-location
            })
          )
          
          (var-set custody-transfer-counter transfer-id)
          (ok transfer-id)
        )
      ERR-SPECIMEN-NOT-FOUND
    )
  )
)

;; Update transport status
(define-public (update-transport
    (specimen-id uint)
    (location (string-ascii 100))
    (status uint)
    (notes (string-ascii 200)))
  (let
    (
      (current-time (unwrap-panic (get-block-info? time u0)))
    )
    (asserts! (is-authorized-handler tx-sender) ERR-HANDLER-NOT-AUTHORIZED)
    
    (match (map-get? specimens specimen-id)
      specimen-data
        (begin
          (map-set transport-logs { specimen-id: specimen-id, timestamp: current-time } {
            location: location,
            status: status,
            handler: tx-sender,
            notes: notes
          })
          
          (map-set specimens specimen-id
            (merge specimen-data {
              current-location: location,
              status: status
            })
          )
          
          (ok true)
        )
      ERR-SPECIMEN-NOT-FOUND
    )
  )
)

;; Verify label
(define-public (verify-label (specimen-id uint) (barcode (string-ascii 50)))
  (let
    (
      (current-time (unwrap-panic (get-block-info? time u0)))
    )
    (asserts! (is-authorized-handler tx-sender) ERR-HANDLER-NOT-AUTHORIZED)
    
    (match (map-get? specimen-labels specimen-id)
      label-data
        (begin
          (asserts! (is-eq (get barcode label-data) barcode) ERR-INVALID-STATUS)
          
          (map-set specimen-labels specimen-id
            (merge label-data {
              verification-count: (+ (get verification-count label-data) u1),
              last-verified: current-time,
              verified-by: tx-sender
            })
          )
          
          (ok true)
        )
      ERR-SPECIMEN-NOT-FOUND
    )
  )
)

;; Record integrity check
(define-public (record-integrity
    (specimen-id uint)
    (temperature int)
    (container-intact bool)
    (label-verified bool)
    (notes (string-ascii 200)))
  (let
    (
      (check-id (+ (var-get integrity-check-counter) u1))
      (current-time (unwrap-panic (get-block-info? time u0)))
    )
    (asserts! (is-authorized-handler tx-sender) ERR-HANDLER-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? specimens specimen-id)) ERR-SPECIMEN-NOT-FOUND)
    (asserts! (is-valid-temperature temperature) ERR-INVALID-TEMPERATURE)
    
    (map-set integrity-checks check-id {
      specimen-id: specimen-id,
      check-timestamp: current-time,
      temperature: temperature,
      container-intact: container-intact,
      label-verified: label-verified,
      checked-by: tx-sender,
      notes: notes
    })
    
    (var-set integrity-check-counter check-id)
    (ok check-id)
  )
)

;; Flag issue
(define-public (flag-issue
    (specimen-id uint)
    (issue-type (string-ascii 100))
    (description (string-ascii 300)))
  (let
    (
      (issue-id (+ (var-get flagged-issue-counter) u1))
      (current-time (unwrap-panic (get-block-info? time u0)))
    )
    (asserts! (is-authorized-handler tx-sender) ERR-HANDLER-NOT-AUTHORIZED)
    
    (match (map-get? specimens specimen-id)
      specimen-data
        (begin
          (map-set flagged-issues issue-id {
            specimen-id: specimen-id,
            issue-type: issue-type,
            description: description,
            reported-by: tx-sender,
            report-timestamp: current-time,
            is-resolved: false
          })
          
          (map-set specimens specimen-id
            (merge specimen-data {
              is-flagged: true,
              status: STATUS-FLAGGED
            })
          )
          
          (var-set flagged-issue-counter issue-id)
          (ok issue-id)
        )
      ERR-SPECIMEN-NOT-FOUND
    )
  )
)

;; Resolve flagged issue
(define-public (resolve-issue (issue-id uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-authorized-handler tx-sender)) ERR-NOT-AUTHORIZED)
    
    (match (map-get? flagged-issues issue-id)
      issue-data
        (begin
          (map-set flagged-issues issue-id
            (merge issue-data { is-resolved: true })
          )
          (ok true)
        )
      ERR-SPECIMEN-NOT-FOUND
    )
  )
)

;; Authorize handler
(define-public (authorize-handler
    (handler principal)
    (name (string-ascii 100))
    (facility (string-ascii 100))
    (role (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set authorized-handlers handler {
      name: name,
      facility: facility,
      role: role,
      is-active: true
    })
    
    (ok true)
  )
)

;; Deactivate handler
(define-public (deactivate-handler (handler principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (match (map-get? authorized-handlers handler)
      handler-data
        (begin
          (map-set authorized-handlers handler
            (merge handler-data { is-active: false })
          )
          (ok true)
        )
      ERR-HANDLER-NOT-AUTHORIZED
    )
  )
)

;; Read-Only Functions

;; Get specimen info
(define-read-only (get-specimen-info (specimen-id uint))
  (map-get? specimens specimen-id)
)

;; Get custody chain
(define-read-only (get-custody-transfer (specimen-id uint) (transfer-id uint))
  (map-get? custody-chain { specimen-id: specimen-id, transfer-id: transfer-id })
)

;; Get transport status
(define-read-only (get-transport-log (specimen-id uint) (timestamp uint))
  (map-get? transport-logs { specimen-id: specimen-id, timestamp: timestamp })
)

;; Get integrity check
(define-read-only (get-integrity-check (check-id uint))
  (map-get? integrity-checks check-id)
)

;; Verify handler authorization
(define-read-only (is-handler-authorized (handler principal))
  (ok (is-authorized-handler handler))
)

;; Get handler info
(define-read-only (get-handler-info (handler principal))
  (map-get? authorized-handlers handler)
)

;; Get flagged issue
(define-read-only (get-flagged-issue (issue-id uint))
  (map-get? flagged-issues issue-id)
)

;; Get specimen label
(define-read-only (get-specimen-label (specimen-id uint))
  (map-get? specimen-labels specimen-id)
)

;; Get total specimens
(define-read-only (get-total-specimens)
  (ok (var-get specimen-counter))
)

;; Get total custody transfers
(define-read-only (get-total-custody-transfers)
  (ok (var-get custody-transfer-counter))
)

;; Get total integrity checks
(define-read-only (get-total-integrity-checks)
  (ok (var-get integrity-check-counter))
)

;; Get total flagged issues
(define-read-only (get-total-flagged-issues)
  (ok (var-get flagged-issue-counter))
)

