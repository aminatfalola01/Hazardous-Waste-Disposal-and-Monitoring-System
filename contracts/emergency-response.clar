;; Emergency Response Contract
;; Incident reporting, contamination tracking, and emergency coordination

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u500))
(define-constant ERR-INCIDENT-NOT-FOUND (err u501))
(define-constant ERR-INVALID-SEVERITY (err u502))
(define-constant ERR-ALREADY-RESOLVED (err u503))
(define-constant ERR-INVALID-COORDINATES (err u504))

;; Data Variables
(define-data-var next-incident-id uint u1)
(define-data-var emergency-hotline (string-ascii 20) "1-800-HAZMAT-911")
(define-data-var response-team-active bool false)

;; Data Maps
(define-map emergency-incidents
  { incident-id: uint }
  {
    reporter: principal,
    incident-type: (string-ascii 50),
    severity: uint,
    location-lat: int,
    location-lon: int,
    description: (string-ascii 300),
    waste-involved: (optional uint),
    facility-involved: (optional uint),
    transport-involved: (optional uint),
    reported-at: uint,
    status: (string-ascii 20),
    response-team-assigned: (optional principal),
    estimated-containment-time: (optional uint)
  }
)

(define-map contamination-zones
  { zone-id: uint }
  {
    incident-id: uint,
    center-lat: int,
    center-lon: int,
    radius-meters: uint,
    contamination-type: (string-ascii 50),
    severity-level: uint,
    established-at: uint,
    evacuation-required: bool,
    cleanup-status: (string-ascii 20),
    estimated-cleanup-duration: uint
  }
)

(define-map response-teams
  { team-id: principal }
  {
    team-name: (string-ascii 100),
    specialization: (string-ascii 50),
    certification-level: uint,
    active-incidents: uint,
    total-responses: uint,
    average-response-time: uint,
    equipment-status: (string-ascii 20),
    last-deployment: (optional uint)
  }
)

(define-map emergency-contacts
  { contact-type: (string-ascii 30) }
  {
    organization: (string-ascii 100),
    phone: (string-ascii 20),
    email: (string-ascii 50),
    response-capability: (string-ascii 100),
    availability: (string-ascii 20)
  }
)

;; Fixed type mismatch - description now matches incident description length
(define-map incident-timeline
  { incident-id: uint, sequence: uint }
  {
    timestamp: uint,
    event-type: (string-ascii 50),
    description: (string-ascii 300),
    responsible-party: principal,
    status-change: (optional (string-ascii 20))
  }
)

;; Read-only functions
(define-read-only (get-incident (incident-id uint))
  (map-get? emergency-incidents { incident-id: incident-id })
)

(define-read-only (get-contamination-zone (zone-id uint))
  (map-get? contamination-zones { zone-id: zone-id })
)

(define-read-only (get-response-team (team-id principal))
  (map-get? response-teams { team-id: team-id })
)

(define-read-only (get-emergency-contact (contact-type (string-ascii 30)))
  (map-get? emergency-contacts { contact-type: contact-type })
)

(define-read-only (get-incident-timeline (incident-id uint) (sequence uint))
  (map-get? incident-timeline { incident-id: incident-id, sequence: sequence })
)

(define-read-only (get-emergency-hotline)
  (var-get emergency-hotline)
)

(define-read-only (is-high-priority-incident (incident-id uint))
  (match (get-incident incident-id)
    incident-data (>= (get severity incident-data) u7)
    false
  )
)

;; Public functions
(define-public (register-response-team
  (team-name (string-ascii 100))
  (specialization (string-ascii 50))
  (certification-level uint)
  (equipment-status (string-ascii 20)))
  ;; Fixed let binding by properly handling the result
  (begin
    (asserts! (is-none (map-get? response-teams { team-id: tx-sender })) ERR-NOT-AUTHORIZED)
    (asserts! (<= certification-level u5) ERR-INVALID-SEVERITY)

    (map-set response-teams
      { team-id: tx-sender }
      {
        team-name: team-name,
        specialization: specialization,
        certification-level: certification-level,
        active-incidents: u0,
        total-responses: u0,
        average-response-time: u0,
        equipment-status: equipment-status,
        last-deployment: none
      }
    )
    (ok tx-sender)
  )
)

(define-public (report-emergency-incident
  (incident-type (string-ascii 50))
  (severity uint)
  (location-lat int)
  (location-lon int)
  (description (string-ascii 300))
  (waste-involved (optional uint))
  (facility-involved (optional uint))
  (transport-involved (optional uint)))
  ;; Fixed let binding by properly handling intermediate results
  (let (
    (incident-id (var-get next-incident-id))
    (reporter tx-sender)
  )
    ;; Validate inputs
    (asserts! (<= severity u10) ERR-INVALID-SEVERITY)
    (asserts! (and (>= location-lat -90000000) (<= location-lat 90000000)) ERR-INVALID-COORDINATES)
    (asserts! (and (>= location-lon -180000000) (<= location-lon 180000000)) ERR-INVALID-COORDINATES)

    ;; Create incident record
    (map-set emergency-incidents
      { incident-id: incident-id }
      {
        reporter: reporter,
        incident-type: incident-type,
        severity: severity,
        location-lat: location-lat,
        location-lon: location-lon,
        description: description,
        waste-involved: waste-involved,
        facility-involved: facility-involved,
        transport-involved: transport-involved,
        reported-at: block-height,
        status: "REPORTED",
        response-team-assigned: none,
        estimated-containment-time: none
      }
    )

    ;; Create initial timeline entry
    (map-set incident-timeline
      { incident-id: incident-id, sequence: u1 }
      {
        timestamp: block-height,
        event-type: "INCIDENT-REPORTED",
        description: description,
        responsible-party: reporter,
        status-change: (some "REPORTED")
      }
    )

    ;; Update counter
    (var-set next-incident-id (+ incident-id u1))

    ;; Auto-assign response team for high severity incidents
    (if (>= severity u7)
      (begin
        (try! (auto-assign-response-team incident-id))
        (ok incident-id)
      )
      (ok incident-id)
    )
  )
)

(define-public (assign-response-team (incident-id uint) (team-id principal))
  (let (
    (incident-data (unwrap! (get-incident incident-id) ERR-INCIDENT-NOT-FOUND))
    (team-data (unwrap! (get-response-team team-id) ERR-NOT-AUTHORIZED))
  )
    ;; Only contract owner can assign teams
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status incident-data) "REPORTED") ERR-ALREADY-RESOLVED)

    ;; Update incident
    (map-set emergency-incidents
      { incident-id: incident-id }
      (merge incident-data {
        response-team-assigned: (some team-id),
        status: "RESPONSE-ASSIGNED",
        estimated-containment-time: (some (+ block-height u144))
      })
    )

    ;; Update team stats
    (map-set response-teams
      { team-id: team-id }
      (merge team-data {
        active-incidents: (+ (get active-incidents team-data) u1),
        last-deployment: (some block-height)
      })
    )

    ;; Add timeline entry
    (map-set incident-timeline
      { incident-id: incident-id, sequence: u2 }
      {
        timestamp: block-height,
        event-type: "RESPONSE-TEAM-ASSIGNED",
        description: "Emergency response team assigned to incident",
        responsible-party: tx-sender,
        status-change: (some "RESPONSE-ASSIGNED")
      }
    )

    (ok true)
  )
)

(define-public (establish-contamination-zone
  (incident-id uint)
  (zone-id uint)
  (radius-meters uint)
  (contamination-type (string-ascii 50))
  (severity-level uint)
  (evacuation-required bool)
  (estimated-cleanup-duration uint))
  (let (
    (incident-data (unwrap! (get-incident incident-id) ERR-INCIDENT-NOT-FOUND))
  )
    ;; Only contract owner or assigned response team can establish zones
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER)
                  (match (get response-team-assigned incident-data)
                    team-id (is-eq tx-sender team-id)
                    false)) ERR-NOT-AUTHORIZED)

    ;; Create contamination zone
    (map-set contamination-zones
      { zone-id: zone-id }
      {
        incident-id: incident-id,
        center-lat: (get location-lat incident-data),
        center-lon: (get location-lon incident-data),
        radius-meters: radius-meters,
        contamination-type: contamination-type,
        severity-level: severity-level,
        established-at: block-height,
        evacuation-required: evacuation-required,
        cleanup-status: "ASSESSMENT",
        estimated-cleanup-duration: estimated-cleanup-duration
      }
    )

    ;; Update incident status
    (map-set emergency-incidents
      { incident-id: incident-id }
      (merge incident-data { status: "CONTAINMENT-ACTIVE" })
    )

    ;; Add timeline entry
    (map-set incident-timeline
      { incident-id: incident-id, sequence: u3 }
      {
        timestamp: block-height,
        event-type: "CONTAMINATION-ZONE-ESTABLISHED",
        description: "Contamination zone established and containment initiated",
        responsible-party: tx-sender,
        status-change: (some "CONTAINMENT-ACTIVE")
      }
    )

    (ok true)
  )
)

(define-public (update-incident-status (incident-id uint) (new-status (string-ascii 20)) (update-description (string-ascii 300)))
  (let (
    (incident-data (unwrap! (get-incident incident-id) ERR-INCIDENT-NOT-FOUND))
  )
    ;; Only contract owner or assigned response team can update status
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER)
                  (match (get response-team-assigned incident-data)
                    team-id (is-eq tx-sender team-id)
                    false)) ERR-NOT-AUTHORIZED)

    ;; Update incident
    (map-set emergency-incidents
      { incident-id: incident-id }
      (merge incident-data { status: new-status })
    )

    ;; Add timeline entry
    (map-set incident-timeline
      { incident-id: incident-id, sequence: u4 }
      {
        timestamp: block-height,
        event-type: "STATUS-UPDATE",
        description: update-description,
        responsible-party: tx-sender,
        status-change: (some new-status)
      }
    )

    ;; If incident is resolved, update team stats
    (if (is-eq new-status "RESOLVED")
      (match (get response-team-assigned incident-data)
        team-id (match (get-response-team team-id)
          team-data (begin
            (map-set response-teams
              { team-id: team-id }
              (merge team-data {
                active-incidents: (- (get active-incidents team-data) u1),
                total-responses: (+ (get total-responses team-data) u1)
              })
            )
            true
          )
          false
        )
        true
      )
      true
    )

    (ok true)
  )
)

(define-public (set-emergency-contact
  (contact-type (string-ascii 30))
  (organization (string-ascii 100))
  (phone (string-ascii 20))
  (email (string-ascii 50))
  (response-capability (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (map-set emergency-contacts
      { contact-type: contact-type }
      {
        organization: organization,
        phone: phone,
        email: email,
        response-capability: response-capability,
        availability: "24/7"
      }
    )
    (ok true)
  )
)

;; Private functions
(define-private (auto-assign-response-team (incident-id uint))
  (let ((incident-data (unwrap! (get-incident incident-id) ERR-INCIDENT-NOT-FOUND)))
    ;; Simple auto-assignment logic - would be more sophisticated in production
    (map-set emergency-incidents
      { incident-id: incident-id }
      (merge incident-data {
        status: "AUTO-ASSIGNED",
        estimated-containment-time: (some (+ block-height u72)) ;; ~12 hours for high priority
      })
    )
    (ok true)
  )
)
