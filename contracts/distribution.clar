;; Gene Therapy Distribution Contract
;; Central coordinator for manufacturing, cold chain, patient treatment, and compliance

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u500))
(define-constant ERR-INVENTORY-NOT-FOUND (err u501))
(define-constant ERR-INSUFFICIENT-INVENTORY (err u502))
(define-constant ERR-INVALID-INPUT (err u503))
(define-constant ERR-ALLOCATION-FAILED (err u504))
(define-constant ERR-FACILITY-NOT-FOUND (err u505))
(define-constant ERR-EXPIRED-PRODUCT (err u506))
(define-constant ERR-QUALITY-FAILED (err u507))
(define-constant ERR-DISTRIBUTION-BLOCKED (err u508))

;; Inventory Status Types
(define-constant AVAILABLE u1)
(define-constant ALLOCATED u2)
(define-constant IN-TRANSIT u3)
(define-constant EXPIRED u4)
(define-constant QUARANTINED u5)

;; Priority Levels
(define-constant CRITICAL u1)
(define-constant HIGH u2)
(define-constant NORMAL u3)
(define-constant LOW u4)

;; Data Variables
(define-data-var next-inventory-id uint u1)
(define-data-var next-allocation-id uint u1)
(define-data-var next-order-id uint u1)
(define-data-var next-facility-id uint u1)

;; Data Maps
(define-map inventory
  { inventory-id: uint }
  {
    batch-id: uint,
    facility-id: uint,
    product-type: (string-ascii 50),
    quantity: uint,
    reserved-quantity: uint,
    expiry-date: uint,
    status: uint,
    quality-verified: bool,
    last-updated: uint,
    custodian: principal
  }
)

(define-map facilities
  { facility-id: uint }
  {
    facility-name: (string-ascii 100),
    facility-type: (string-ascii 30),
    location: (string-ascii 150),
    capacity: uint,
    current-inventory: uint,
    manager: principal,
    authorized: bool,
    compliance-status: uint
  }
)

(define-map allocations
  { allocation-id: uint }
  {
    inventory-id: uint,
    patient-id: uint,
    treatment-id: uint,
    allocated-quantity: uint,
    allocation-date: uint,
    priority: uint,
    status: (string-ascii 20),
    allocated-by: principal,
    target-facility: uint
  }
)

(define-map distribution-orders
  { order-id: uint }
  {
    from-facility: uint,
    to-facility: uint,
    batch-id: uint,
    quantity: uint,
    order-date: uint,
    required-date: uint,
    priority: uint,
    status: (string-ascii 20),
    shipment-id: uint,
    ordered-by: principal
  }
)

(define-map reorder-rules
  { facility-id: uint, product-type: (string-ascii 50) }
  {
    minimum-stock: uint,
    reorder-quantity: uint,
    lead-time-days: uint,
    supplier-facility: uint,
    auto-reorder: bool
  }
)

(define-map quality-checks
  { inventory-id: uint, check-sequence: uint }
  {
    check-date: uint,
    check-type: (string-ascii 30),
    result: (string-ascii 20),
    inspector: principal,
    notes: (string-ascii 200),
    passed: bool
  }
)

(define-map authorized-distributors principal bool)
(define-map authorized-facilities-managers principal bool)

;; Contract References (in real implementation, these would be actual contract addresses)
(define-data-var manufacturing-contract principal tx-sender)
(define-data-var cold-chain-contract principal tx-sender)
(define-data-var patient-treatment-contract principal tx-sender)
(define-data-var regulatory-compliance-contract principal tx-sender)

;; Authorization Functions
(define-public (add-distributor (distributor principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-distributors distributor true))
  )
)

(define-public (add-facility-manager (manager principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-facilities-managers manager true))
  )
)

(define-read-only (is-authorized-distributor (distributor principal))
  (default-to false (map-get? authorized-distributors distributor))
)

(define-read-only (is-authorized-facility-manager (manager principal))
  (default-to false (map-get? authorized-facilities-managers manager))
)

;; Facility Management Functions
(define-public (register-facility
  (facility-name (string-ascii 100))
  (facility-type (string-ascii 30))
  (location (string-ascii 150))
  (capacity uint)
  (manager principal)
)
  (let
    (
      (facility-id (var-get next-facility-id))
    )
    (asserts! (is-authorized-distributor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> capacity u0) ERR-INVALID-INPUT)

    (map-set facilities
      { facility-id: facility-id }
      {
        facility-name: facility-name,
        facility-type: facility-type,
        location: location,
        capacity: capacity,
        current-inventory: u0,
        manager: manager,
        authorized: true,
        compliance-status: u1
      }
    )

    (var-set next-facility-id (+ facility-id u1))
    (ok facility-id)
  )
)

;; Inventory Management Functions
(define-public (add-inventory
  (batch-id uint)
  (facility-id uint)
  (product-type (string-ascii 50))
  (quantity uint)
  (expiry-date uint)
)
  (let
    (
      (inventory-id (var-get next-inventory-id))
      (facility (unwrap! (map-get? facilities { facility-id: facility-id }) ERR-FACILITY-NOT-FOUND))
    )
    (asserts! (is-authorized-facility-manager tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get manager facility) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0) ERR-INVALID-INPUT)
    (asserts! (> expiry-date block-height) ERR-INVALID-INPUT)

    ;; Verify batch exists and is validated (would call manufacturing contract)
    (asserts! (verify-batch-quality batch-id) ERR-QUALITY-FAILED)

    (map-set inventory
      { inventory-id: inventory-id }
      {
        batch-id: batch-id,
        facility-id: facility-id,
        product-type: product-type,
        quantity: quantity,
        reserved-quantity: u0,
        expiry-date: expiry-date,
        status: AVAILABLE,
        quality-verified: true,
        last-updated: block-height,
        custodian: tx-sender
      }
    )

    ;; Update facility inventory count
    (map-set facilities
      { facility-id: facility-id }
      (merge facility { current-inventory: (+ (get current-inventory facility) quantity) })
    )

    (var-set next-inventory-id (+ inventory-id u1))
    (ok inventory-id)
  )
)

(define-public (allocate-inventory
  (inventory-id uint)
  (patient-id uint)
  (treatment-id uint)
  (requested-quantity uint)
  (priority uint)
  (target-facility uint)
)
  (let
    (
      (allocation-id (var-get next-allocation-id))
      (inventory-item (unwrap! (map-get? inventory { inventory-id: inventory-id }) ERR-INVENTORY-NOT-FOUND))
      (available-quantity (- (get quantity inventory-item) (get reserved-quantity inventory-item)))
    )
    (asserts! (is-authorized-distributor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (>= available-quantity requested-quantity) ERR-INSUFFICIENT-INVENTORY)
    (asserts! (is-eq (get status inventory-item) AVAILABLE) ERR-DISTRIBUTION-BLOCKED)
    (asserts! (> (get expiry-date inventory-item) block-height) ERR-EXPIRED-PRODUCT)
    (asserts! (<= priority u4) ERR-INVALID-INPUT)

    ;; Verify patient eligibility (would call patient-treatment contract)
    (asserts! (verify-patient-eligibility patient-id treatment-id) ERR-NOT-AUTHORIZED)

    ;; Create allocation record
    (map-set allocations
      { allocation-id: allocation-id }
      {
        inventory-id: inventory-id,
        patient-id: patient-id,
        treatment-id: treatment-id,
        allocated-quantity: requested-quantity,
        allocation-date: block-height,
        priority: priority,
        status: "allocated",
        allocated-by: tx-sender,
        target-facility: target-facility
      }
    )

    ;; Update inventory reservation
    (map-set inventory
      { inventory-id: inventory-id }
      (merge inventory-item {
        reserved-quantity: (+ (get reserved-quantity inventory-item) requested-quantity),
        status: ALLOCATED,
        last-updated: block-height
      })
    )

    (var-set next-allocation-id (+ allocation-id u1))
    (ok allocation-id)
  )
)

;; Distribution Order Functions
(define-public (create-distribution-order
  (from-facility uint)
  (to-facility uint)
  (batch-id uint)
  (quantity uint)
  (required-date uint)
  (priority uint)
)
  (let
    (
      (order-id (var-get next-order-id))
    )
    (asserts! (is-authorized-distributor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0) ERR-INVALID-INPUT)
    (asserts! (> required-date block-height) ERR-INVALID-INPUT)
    (asserts! (<= priority u4) ERR-INVALID-INPUT)

    ;; Verify facilities exist
    (asserts! (is-some (map-get? facilities { facility-id: from-facility })) ERR-FACILITY-NOT-FOUND)
    (asserts! (is-some (map-get? facilities { facility-id: to-facility })) ERR-FACILITY-NOT-FOUND)

    (map-set distribution-orders
      { order-id: order-id }
      {
        from-facility: from-facility,
        to-facility: to-facility,
        batch-id: batch-id,
        quantity: quantity,
        order-date: block-height,
        required-date: required-date,
        priority: priority,
        status: "pending",
        shipment-id: u0,
        ordered-by: tx-sender
      }
    )

    (var-set next-order-id (+ order-id u1))
    (ok order-id)
  )
)

(define-public (fulfill-distribution-order (order-id uint) (shipment-id uint))
  (let
    (
      (order (unwrap! (map-get? distribution-orders { order-id: order-id }) ERR-INVENTORY-NOT-FOUND))
    )
    (asserts! (is-authorized-distributor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order) "pending") ERR-DISTRIBUTION-BLOCKED)

    ;; Create shipment (would call cold-chain contract)
    (asserts! (create-shipment-record (get batch-id order) (get from-facility order) (get to-facility order)) ERR-ALLOCATION-FAILED)

    (ok (map-set distribution-orders
      { order-id: order-id }
      (merge order {
        status: "in-transit",
        shipment-id: shipment-id
      })
    ))
  )
)

;; Automated Reordering Functions
(define-public (set-reorder-rule
  (facility-id uint)
  (product-type (string-ascii 50))
  (minimum-stock uint)
  (reorder-quantity uint)
  (lead-time-days uint)
  (supplier-facility uint)
  (auto-reorder bool)
)
  (let
    (
      (facility (unwrap! (map-get? facilities { facility-id: facility-id }) ERR-FACILITY-NOT-FOUND))
    )
    (asserts! (is-eq (get manager facility) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> minimum-stock u0) ERR-INVALID-INPUT)
    (asserts! (> reorder-quantity u0) ERR-INVALID-INPUT)

    (ok (map-set reorder-rules
      { facility-id: facility-id, product-type: product-type }
      {
        minimum-stock: minimum-stock,
        reorder-quantity: reorder-quantity,
        lead-time-days: lead-time-days,
        supplier-facility: supplier-facility,
        auto-reorder: auto-reorder
      }
    ))
  )
)

(define-public (check-reorder-triggers (facility-id uint))
  (begin
    (asserts! (is-authorized-distributor tx-sender) ERR-NOT-AUTHORIZED)
    ;; In real implementation, would check inventory levels against reorder rules
    ;; and automatically create orders when thresholds are met
    (ok true)
  )
)

;; Quality Control Functions
(define-public (perform-quality-check
  (inventory-id uint)
  (check-type (string-ascii 30))
  (result (string-ascii 20))
  (notes (string-ascii 200))
)
  (let
    (
      (inventory-item (unwrap! (map-get? inventory { inventory-id: inventory-id }) ERR-INVENTORY-NOT-FOUND))
      (check-sequence (get-quality-check-sequence inventory-id))
      (passed (is-eq result "pass"))
    )
    (asserts! (is-authorized-facility-manager tx-sender) ERR-NOT-AUTHORIZED)

    (map-set quality-checks
      { inventory-id: inventory-id, check-sequence: check-sequence }
      {
        check-date: block-height,
        check-type: check-type,
        result: result,
        inspector: tx-sender,
        notes: notes,
        passed: passed
      }
    )

    ;; Update inventory quality status
    (if (not passed)
      (map-set inventory
        { inventory-id: inventory-id }
        (merge inventory-item {
          status: QUARANTINED,
          quality-verified: false,
          last-updated: block-height
        })
      )
      true
    )

    (ok check-sequence)
  )
)

;; Helper Functions
(define-read-only (verify-batch-quality (batch-id uint))
  ;; In real implementation, would call manufacturing contract
  true
)

(define-read-only (verify-patient-eligibility (patient-id uint) (treatment-id uint))
  ;; In real implementation, would call patient-treatment contract
  true
)

(define-read-only (create-shipment-record (batch-id uint) (from-facility uint) (to-facility uint))
  ;; In real implementation, would call cold-chain contract
  true
)

(define-read-only (get-quality-check-sequence (inventory-id uint))
  ;; Simplified - would count existing quality checks
  u1
)

;; Read-only Functions
(define-read-only (get-inventory (inventory-id uint))
  (map-get? inventory { inventory-id: inventory-id })
)

(define-read-only (get-facility (facility-id uint))
  (map-get? facilities { facility-id: facility-id })
)

(define-read-only (get-allocation (allocation-id uint))
  (map-get? allocations { allocation-id: allocation-id })
)

(define-read-only (get-distribution-order (order-id uint))
  (map-get? distribution-orders { order-id: order-id })
)

(define-read-only (get-reorder-rule (facility-id uint) (product-type (string-ascii 50)))
  (map-get? reorder-rules { facility-id: facility-id, product-type: product-type })
)

(define-read-only (get-quality-check (inventory-id uint) (check-sequence uint))
  (map-get? quality-checks { inventory-id: inventory-id, check-sequence: check-sequence })
)

;; Query Functions
(define-read-only (get-facility-inventory (facility-id uint))
  ;; Would return list of inventory items at the facility
  (list)
)

(define-read-only (get-available-inventory (product-type (string-ascii 50)))
  ;; Would return list of available inventory for the product type
  (list)
)

(define-read-only (get-expiring-inventory (days-ahead uint))
  ;; Would return list of inventory expiring within specified days
  (list)
)

(define-read-only (get-pending-orders (facility-id uint))
  ;; Would return list of pending orders for the facility
  (list)
)

(define-read-only (get-patient-allocations (patient-id uint))
  ;; Would return list of allocations for the patient
  (list)
)

;; System Status Functions
(define-read-only (get-system-status)
  ;; Would return overall system health and status
  {
    total-facilities: (var-get next-facility-id),
    total-inventory-items: (var-get next-inventory-id),
    total-allocations: (var-get next-allocation-id),
    total-orders: (var-get next-order-id)
  }
)

;; Initialize contract owner as authorized distributor and facility manager
(map-set authorized-distributors CONTRACT-OWNER true)
(map-set authorized-facilities-managers CONTRACT-OWNER true)
