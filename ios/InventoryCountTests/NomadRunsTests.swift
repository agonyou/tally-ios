//  NomadRunsTests.swift
//  InventoryCountTests
//
//  Unit tests for Nomad proposal run resolution, midnight UTC boundary, and time zone formatting.

import XCTest
@testable import InventoryCount

final class NomadRunsTests: XCTestCase {

    func testMidnightUTCBoundaryResolution() {
        let runA_PO = ProposalDoc(
            id: "po::store-001::2026-11-23",
            dictionary: [
                "type": "proposal",
                "kind": "purchase_order",
                "day": "2026-11-23",
                "store_id": "store-001",
                "created_at": "2026-11-23T23:55:00Z",
                "lines": [
                    ["sku": "SKU-PO-1", "item_name": "Egg", "reason": "Low stock", "on_hand": 0, "order_quantity": 120]
                ]
            ]
        )!

        let runB_Replenish = ProposalDoc(
            id: "replenish::2026-11-24",
            dictionary: [
                "type": "proposal",
                "kind": "replenishment",
                "day": "2026-11-24",
                "store_id": "store-001",
                "created_at": "2026-11-24T00:05:00Z",
                "transfers": [
                    ["sku": "SKU-1", "item_name": "Item 1", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-2", "item_name": "Item 2", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-3", "item_name": "Item 3", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-4", "item_name": "Item 4", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-5", "item_name": "Item 5", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-6", "item_name": "Item 6", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100]
                ]
            ]
        )!

        XCTAssertTrue(runB_Replenish.isNewer(than: runA_PO), "Run B (00:05 UTC) must be newer than Run A (23:55 UTC)")
        XCTAssertFalse(runA_PO.isNewer(than: runB_Replenish), "Run A must not be newer than Run B")

        let list = [runA_PO, runB_Replenish]
        let newest = list.max(by: { !$0.isNewer(than: $1) })
        XCTAssertEqual(newest?.id, "replenish::2026-11-24")
        XCTAssertEqual(newest?.transfers.count, 6)
        XCTAssertEqual(newest?.transfers.reduce(0, { $0 + $1.unitsPerStore }), 288)
    }

    func testSameDayMultipleRuns() {
        let run1_ReplenishMorning = ProposalDoc(
            id: "replenish::2026-11-23::run1",
            dictionary: [
                "type": "proposal",
                "kind": "replenishment",
                "day": "2026-11-23",
                "store_id": "store-001",
                "created_at": "2026-11-23T14:00:00Z",
                "transfers": [
                    ["sku": "SKU-1", "item_name": "Item 1", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-2", "item_name": "Item 2", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100]
                ]
            ]
        )!

        let run2_ReplenishAfternoon = ProposalDoc(
            id: "replenish::2026-11-23::run2",
            dictionary: [
                "type": "proposal",
                "kind": "replenishment",
                "day": "2026-11-23",
                "store_id": "store-001",
                "created_at": "2026-11-23T16:30:00Z",
                "transfers": [
                    ["sku": "SKU-1", "item_name": "Item 1", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-2", "item_name": "Item 2", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-3", "item_name": "Item 3", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-4", "item_name": "Item 4", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-5", "item_name": "Item 5", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100],
                    ["sku": "SKU-6", "item_name": "Item 6", "priority": "high", "reason": "DC Push", "to_store_ids": ["store-001"], "units_per_store": 48, "dc_reserve_units": 100]
                ]
            ]
        )!

        XCTAssertTrue(run2_ReplenishAfternoon.isNewer(than: run1_ReplenishMorning), "Run 2 must be newer than Run 1")

        var newestMap: [ProposalDoc.Kind: ProposalDoc] = [:]
        for p in [run1_ReplenishMorning, run2_ReplenishAfternoon] {
            if let seen = newestMap[p.kind], !p.isNewer(than: seen) {
                continue
            }
            newestMap[p.kind] = p
        }

        XCTAssertEqual(newestMap[.replenishment]?.id, "replenish::2026-11-23::run2")
        XCTAssertEqual(newestMap[.replenishment]?.transfers.count, 6)
    }

    func testRelativeTimeFormattingAcrossTimezones() {
        var calMST = Calendar(identifier: .gregorian)
        calMST.timeZone = TimeZone(identifier: "America/Denver")!

        let simulatedNow = ProposalDoc.parseDate("2026-11-23T17:00:00Z")!
        let planned5MinAgo = ProposalDoc.parseDate("2026-11-23T16:55:00Z")!
        let planned30SecAgo = ProposalDoc.parseDate("2026-11-23T16:59:45Z")!
        let plannedYesterday = ProposalDoc.parseDate("2026-11-22T17:00:00Z")!

        let justNowStr = ProposalDoc.relativeTimeString(from: planned30SecAgo, day: "2026-11-23", relativeTo: simulatedNow, calendar: calMST)
        XCTAssertEqual(justNowStr, "just now")

        let fiveMinStr = ProposalDoc.relativeTimeString(from: planned5MinAgo, day: "2026-11-23", relativeTo: simulatedNow, calendar: calMST)
        XCTAssertTrue(fiveMinStr.contains("5") && (fiveMinStr.contains("min") || fiveMinStr.contains("minute")), "Got: \(fiveMinStr)")

        let yesterdayStr = ProposalDoc.relativeTimeString(from: plannedYesterday, day: "2026-11-22", relativeTo: simulatedNow, calendar: calMST)
        XCTAssertTrue(yesterdayStr.contains("yesterday") || yesterdayStr.contains("1 day ago"), "Got: \(yesterdayStr)")
    }

    func testTimestampParsingWithFractionalSecondsAndDateAddOutput() {
        // 1. Output from Couchbase NOW_UTC() with fractional seconds and UTC 'Z'
        let nowUTCString = "2026-11-23T08:43:20.123Z"
        let parsedDeliveryDate = ISO8601DateFormatter.cblDate(nowUTCString)
        XCTAssertNotNil(parsedDeliveryDate, "cblDate must accept NOW_UTC() with fractional seconds")

        let parsedProposalDate = ProposalDoc.parseDate(nowUTCString)
        XCTAssertNotNil(parsedProposalDate, "ProposalDoc.parseDate must accept NOW_UTC() with fractional seconds")

        let parsedColdChainDate = ColdChainEvent.date(nowUTCString)
        XCTAssertNotNil(parsedColdChainDate, "ColdChainEvent.date must accept NOW_UTC() with fractional seconds")

        // 2. Output from DATE_ADD_STR(NOW_UTC(), 3, "hour")
        let dateAddString = "2026-11-23T11:43:20.123Z"
        let parsedETA = ISO8601DateFormatter.cblDate(dateAddString)
        XCTAssertNotNil(parsedETA, "cblDate must accept DATE_ADD_STR output with fractional seconds")
        XCTAssertEqual(parsedETA!.timeIntervalSince(parsedDeliveryDate!), 3 * 3600, accuracy: 0.001)

        // 3. Whole seconds ISO-8601 timestamp (e.g. from DATE_FORMAT_STR or standard writers)
        let wholeSecondsString = "2026-11-23T08:43:20Z"
        XCTAssertNotNil(ISO8601DateFormatter.cblDate(wholeSecondsString), "cblDate must accept whole seconds ISO8601")
        XCTAssertNotNil(ProposalDoc.parseDate(wholeSecondsString), "ProposalDoc.parseDate must accept whole seconds ISO8601")
        XCTAssertNotNil(ColdChainEvent.date(wholeSecondsString), "ColdChainEvent.date must accept whole seconds ISO8601")
    }

    func testReplicationPullOnlySafeguardForSeededRuns() {
        let testArgs = [
            "-tallyDemo",
            "-tallyNonZeroCounts",
            "-tallyReseed",
            "-tallyColdChainDemo",
            "-tallyArrival",
            "-tallyPending3",
            "-tallySyncing",
            "-tallySynced"
        ]

        for arg in testArgs {
            XCTAssertTrue(ReplicationManager.isSeeded(arguments: ["MyApp", arg]), "\(arg) must trigger the seeded run safeguard")
        }

        let normalArgs = ["MyApp", "-tallyRoute", "sheet", "-tally.team", "store-001"]
        XCTAssertFalse(ReplicationManager.isSeeded(arguments: normalArgs), "Normal production/live run arguments must not be flagged as seeded")

        // Replication-off verification
        XCTAssertTrue(ReplicationManager.isReplicationOff(arguments: ["MyApp", "-tallyReplicationOff"]))
        XCTAssertTrue(ReplicationManager.isReplicationOff(arguments: ["MyApp", "-tallyNoSync"]))
        XCTAssertFalse(ReplicationManager.isReplicationOff(arguments: normalArgs))

        // Pull-only & sim-test isolation verification
        XCTAssertTrue(ReplicationManager.shouldEnforcePullOnly(arguments: ["MyApp", "-tallyPullOnly"], team: "store-001"))
        XCTAssertTrue(ReplicationManager.shouldEnforcePullOnly(arguments: ["MyApp", "-tallyNoPush"], team: "store-001"))
        XCTAssertTrue(ReplicationManager.shouldEnforcePullOnly(arguments: ["MyApp", "-tally.team", "sim-test"], team: "sim-test"))
        XCTAssertFalse(ReplicationManager.shouldEnforcePullOnly(arguments: ["MyApp", "-tally.team", "sim-test", "-tallyAllowPush"], team: "sim-test"))
        XCTAssertFalse(ReplicationManager.shouldEnforcePullOnly(arguments: normalArgs, team: "store-001"))
    }

    func testNewAlertWithNoEventsShowsNotContacted() {
        let key = ColdChainKey(truckID: "TRK-101", day: "2026-11-23", storeID: "store-001", alertID: "coldchain::2026-11-23")
        let freshCase = ColdChainCase(caseID: key.caseID, truckID: key.truckID, storeID: key.storeID, events: [])
        XCTAssertEqual(freshCase.status, .notContacted)
        XCTAssertTrue(freshCase.status.isOpen)
        let text = ColdChainInbox.statusText(freshCase.status, now: Date())
        XCTAssertEqual(text, "Driver not contacted yet")
    }

    func testDriverCargoResolutionAndShipmentLines() {
        let trk101 = Truck(
            id: "truck::TRK-101",
            dictionary: [
                "type": "truck",
                "truck_id": "TRK-101",
                "name": "Freightliner Cascadia #101",
                "current_status": "en_route",
                "driver": ["name": "Marcus Vance"],
                "current_route": [
                    "stops": ["store-001", "store-002"],
                    "assigned_shipments": ["shipment::out::SHP-OUT-8003"]
                ],
                "telematics": [
                    "reefer_temp_f": 34,
                    "set_point_f": 34,
                    "speed_mph": 58,
                    "last_ping": "2026-11-30T18:00:00Z"
                ]
            ]
        )!
        XCTAssertEqual(trk101.assignedShipmentIDs, ["shipment::out::SHP-OUT-8003"])
        XCTAssertEqual(trk101.driftF, 0)

        let shp8003 = Shipment(
            id: "shipment::out::SHP-OUT-8003",
            dictionary: [
                "type": "shipment",
                "shipment_id": "SHP-OUT-8003",
                "status": "en_route",
                "priority": "high",
                "assigned_truck": "truck::TRK-101",
                "destination": ["store_id": "store-001", "name": "Celios Downtown Supermarket", "dock_door": "Loading Bay 1"],
                "metrics": ["total_units": 2880, "pallets": 22],
                "manifest": [
                    ["sku": "SKU-DGM-CLN-2000", "name": "Clorox Disinfecting Wipes", "temperature_class": "ambient", "cases": 80, "total_units": 960],
                    ["sku": "SKU-DGM-CLN-2003", "name": "Gain Original Liquid Detergent", "temperature_class": "ambient", "cases": 60, "total_units": 480]
                ]
            ]
        )!
        let otherShp = Shipment(
            id: "shipment::out::SHP-OUT-9999",
            dictionary: [
                "type": "shipment",
                "shipment_id": "SHP-OUT-9999",
                "status": "at_dock",
                "assigned_truck": "truck::TRK-102",
                "destination": ["store_id": "store-002", "name": "Other Store"]
            ]
        )!

        // Resolves TRK-101 both when team is truck-TRK-101 and when signed in as marcus with default team
        XCTAssertEqual(
            DeliveriesView.driverTruckID(currentTruckID: "TRK-101", role: .driver, username: "marcus", trucks: [trk101]),
            "TRK-101"
        )
        XCTAssertEqual(
            DeliveriesView.driverTruckID(currentTruckID: nil, role: .driver, username: "marcus", trucks: [trk101]),
            "TRK-101"
        )
        XCTAssertNil(
            DeliveriesView.driverTruckID(currentTruckID: nil, role: .crew, username: "bob", trucks: [trk101])
        )

        let cargo = DeliveriesView.driverShipments(for: "TRK-101", truck: trk101, shipments: [otherShp, shp8003])
        XCTAssertEqual(cargo.map(\.shipmentID), ["SHP-OUT-8003"])
        XCTAssertEqual(cargo.first?.lines.count, 2)
    }
}
