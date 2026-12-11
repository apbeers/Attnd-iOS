// NetworkPolicyTests.swift
// AttndTests
//
// NetworkPolicy.swift: the retry backoffs (the same cases as Android's RetryBackoffTest / LiveUpdatesTest), which
// App Attest failures throw the key away, and API-025's join message (Android's JoinErrorsTest).

import XCTest
@testable import Attnd

final class NetworkPolicyTests: XCTestCase {

    // MARK: - Refresh retry

    func testRefreshRetryDoublesFromFifteenSecondsToFiveMinutes() {
        let waits = (1...8).map { RetryBackoff.refreshRetry(failures: $0, unit: 0.5) }
        XCTAssertEqual(waits, [15, 30, 60, 120, 240, 300, 300, 300])
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 0, unit: 0.5), 0)
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 1000, unit: 0.5), 300)   // no overflow
    }

    func testRefreshRetryJitterIsTwentyPercentEachWay() {
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 1, unit: 0), 12)
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 1, unit: 1), 18)
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 9, unit: 0), 240)
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 9, unit: 1), 360)
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 1, unit: -3), 12)        // clamped
        XCTAssertEqual(RetryBackoff.refreshRetry(failures: 1, unit: 7), 18)
        for _ in 0..<100 {
            let wait = RetryBackoff.refreshRetry(failures: 3, unit: Double.random(in: 0...1))
            XCTAssertTrue((48...72).contains(wait), "\(wait)")
        }
    }

    // MARK: - App Attest backoff

    func testAttestRetryTenMinutesDoublingToAnHour() {
        let waits = (1...5).map { RetryBackoff.attestRetry(failures: $0) }
        XCTAssertEqual(waits, [600, 1200, 2400, 3600, 3600])
        XCTAssertEqual(RetryBackoff.attestRetry(failures: 0), 0)
    }

    func testAttestBackoffWaitsAfterAFailureAndOnlyASuccessResetsIt() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var backoff = AttestBackoff()
        XCTAssertTrue(backoff.mayAttest(at: t0))
        backoff.recordFailure(at: t0)
        XCTAssertFalse(backoff.mayAttest(at: t0.addingTimeInterval(1)))
        XCTAssertFalse(backoff.mayAttest(at: t0.addingTimeInterval(599)))
        XCTAssertEqual(backoff.remaining(at: t0.addingTimeInterval(100)), 500)
        XCTAssertTrue(backoff.mayAttest(at: t0.addingTimeInterval(600)))
        XCTAssertEqual(backoff.remaining(at: t0.addingTimeInterval(600)), 0)
        // The second failure in a row waits 20 min.
        let t1 = t0.addingTimeInterval(600)
        backoff.recordFailure(at: t1)
        XCTAssertFalse(backoff.mayAttest(at: t1.addingTimeInterval(1199)))
        XCTAssertTrue(backoff.mayAttest(at: t1.addingTimeInterval(1200)))
        // Nothing but a success clears it (a 401 only drops the JWT).
        backoff.recordSuccess()
        XCTAssertTrue(backoff.mayAttest(at: t1.addingTimeInterval(1)))
        XCTAssertEqual(backoff.failures, 0)
    }

    func testAttestBackoffAllowsAClockSetBack() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var backoff = AttestBackoff()
        backoff.recordFailure(at: t0)
        XCTAssertTrue(backoff.mayAttest(at: t0.addingTimeInterval(-60)))
    }

    // MARK: - App Attest key

    func testOnlyAnInvalidKeyOrARejectedAttestationDiscardsTheKey() {
        XCTAssertTrue(AttestKeyPolicy.discardsKey(after: .attestKey(invalidKey: true)))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .attestKey(invalidKey: false)))   // serverUnavailable & co
        XCTAssertTrue(AttestKeyPolicy.discardsKey(after: .server(status: 400, error: "credentialId in authData does not match key_id")))
        XCTAssertTrue(AttestKeyPolicy.discardsKey(after: .server(status: 400, error: "Certificate chain verification failed: x")))
        XCTAssertTrue(AttestKeyPolicy.discardsKey(after: .server(status: 400, error: nil)))
        // About the request, not the key.
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .server(status: 400, error: "Invalid or expired nonce")))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .server(status: 400, error: "key_id, attestation, and nonce are required")))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .server(status: 400, error: "Invalid JSON")))
        // Temporary trouble keeps the key.
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .server(status: 429, error: "Too many requests")))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .server(status: 500, error: "Internal error")))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .server(status: 503, error: nil)))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .network(offline: false)))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .network(offline: true)))
        XCTAssertFalse(AttestKeyPolicy.discardsKey(after: .keyGeneration))
    }

    func testANoNetworkFailureDoesNotStartTheBackoff() {
        XCTAssertFalse(AttestKeyPolicy.countsTowardBackoff(.network(offline: true)))
        XCTAssertTrue(AttestKeyPolicy.countsTowardBackoff(.network(offline: false)))   // a timeout reached someone
        XCTAssertTrue(AttestKeyPolicy.countsTowardBackoff(.server(status: 503, error: nil)))
        XCTAssertTrue(AttestKeyPolicy.countsTowardBackoff(.attestKey(invalidKey: false)))
    }

    // MARK: - Join errors (API-025)

    func testEventFullShowsTheServersMessage() {
        let message = "This event is full for now: its free trial takes 20 people. Ask the organizer to remove the limit, then try again."
        XCTAssertEqual(JoinErrors.message(code: 409, error: "event_full_free", serverMessage: message), message)
        XCTAssertEqual(JoinErrors.message(code: 409, error: "event_full_free", serverMessage: "  "), JoinErrors.fullFallback)
        XCTAssertEqual(JoinErrors.message(code: 409, error: "event_full_free", serverMessage: nil), JoinErrors.fullFallback)
        XCTAssertEqual(JoinErrors.message(code: 409, error: "event_full_free", serverMessage: String(repeating: "x", count: 400))?.count, 300)
    }

    func testOtherErrorsKeepTheAppsText() {
        XCTAssertNil(JoinErrors.message(code: 409, error: "something_else", serverMessage: "Nope"))
        XCTAssertNil(JoinErrors.message(code: 404, error: nil, serverMessage: nil))
        XCTAssertNil(JoinErrors.message(code: 500, error: "event_full_free", serverMessage: "x"))
    }
}
