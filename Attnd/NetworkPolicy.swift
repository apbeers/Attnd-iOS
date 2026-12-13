// NetworkPolicy.swift
// Attnd (app and App Clip; Foundation only)
//
// Pure rules for how the app reacts when the server or the network fails (unit tested in
// NetworkPolicyTests, also on the Linux harness):
//   - `RetryBackoff`: the waits after failures in a row (the bundle refresh's retry poll and App Attest),
//     the same constants and cases as Android's `RetryBackoff.kt`.
//   - `AttestKeyPolicy`: which App Attest failures make the key worth throwing away.
//   - `JoinErrors`: what the launch screen says for an answer from `join/` (API-025).

import Foundation

// MARK: - Backoff

enum RetryBackoff {
    /// Refresh: the retry poll after the first failed refresh.
    static let refreshFirst: TimeInterval = 15
    /// Refresh: the longest retry poll (thousands of phones at an opening must not keep a struggling server down).
    static let refreshMax: TimeInterval = 5 * 60
    /// Refresh: ±20 % random jitter, so phones that failed together don't retry together.
    static let refreshJitter = 0.2

    /// App Attest: no new attestation for this long after the first failure.
    static let attestFirst: TimeInterval = 10 * 60
    /// App Attest: the longest wait between attestations while they keep failing.
    static let attestMax: TimeInterval = 60 * 60

    /// `first` × 2^(failures − 1), capped at `max`; 0 for no failures.
    static func exponential(failures: Int, first: TimeInterval, max cap: TimeInterval) -> TimeInterval {
        guard failures > 0 else { return 0 }
        // 2^30 × 15 s is far past any cap; stop doubling long before that.
        let doublings = min(failures - 1, 30)
        return min(first * pow(2, Double(doublings)), cap)
    }

    /// The wait before the next refresh after `failures` failed refreshes in a row: 15 s, 30 s, 60 s, 120 s,
    /// 240 s, then 5 min, each ±20 %. `unit` is a uniform random number in 0…1 (0.5 = no jitter).
    static func refreshRetry(failures: Int, unit: Double) -> TimeInterval {
        let base = exponential(failures: failures, first: refreshFirst, max: refreshMax)
        let factor = 1 + (min(max(unit, 0), 1) * 2 - 1) * refreshJitter
        return (base * factor * 1000).rounded() / 1000
    }

    /// The wait after `failures` failed attestations in a row: 10 min, 20 min, 40 min, then 1 h.
    static func attestRetry(failures: Int) -> TimeInterval {
        exponential(failures: failures, first: attestFirst, max: attestMax)
    }
}

/// App Attest's failures in a row since the last success. Only a success resets it: a 401 (which drops the
/// JWT) never does, so a failing attestation isn't retried on every request. Held in memory, so a relaunch
/// tries again at once.
struct AttestBackoff: Equatable, Sendable {
    private(set) var failures = 0
    private(set) var lastFailure: Date?

    mutating func recordFailure(at now: Date) {
        failures += 1
        lastFailure = now
    }

    mutating func recordSuccess() {
        failures = 0
        lastFailure = nil
    }

    /// The current wait (0 without failures).
    var wait: TimeInterval { RetryBackoff.attestRetry(failures: failures) }

    /// Whether a new attestation may start: no failure since the last success, or the wait has passed. A clock
    /// set back before the failure allows it (never stuck).
    func mayAttest(at now: Date) -> Bool {
        guard failures > 0, let lastFailure else { return true }
        let elapsed = now.timeIntervalSince(lastFailure)
        return elapsed < 0 || elapsed >= wait
    }

    /// Seconds until `mayAttest` (0 when it already may).
    func remaining(at now: Date) -> TimeInterval {
        guard !mayAttest(at: now), let lastFailure else { return 0 }
        return max(0, wait - now.timeIntervalSince(lastFailure))
    }
}

// MARK: - App Attest key

/// When to throw the App Attest key away and generate a new one. Apple: retry later with the same key on
/// `serverUnavailable`; a key is only worth replacing when it's invalid. Network trouble, rate limits and
/// server errors keep it.
enum AttestKeyPolicy {
    /// One step of the attestation that failed.
    enum Failure: Equatable, Sendable {
        /// `DCAppAttestService.attestKey` failed; `invalidKey` is `DCError.invalidKey` (the key is unknown to
        /// the Secure Enclave, already attested, or otherwise unusable).
        case attestKey(invalidKey: Bool)
        /// `POST attest/ios/` answered `status` with `error`.
        case server(status: Int, error: String?)
        /// No answer (offline, timeout) or a malformed one.
        case network(offline: Bool)
        /// Key generation itself failed (no key to discard).
        case keyGeneration
    }

    static func discardsKey(after failure: Failure) -> Bool {
        switch failure {
        case .attestKey(let invalidKey):
            return invalidKey
        case .server(let status, let error):
            // attnd-web answers 400 when the attestation object doesn't verify (certificate chain, key id,
            // counter…); a nonce or body problem is about the request, not the key.
            guard status == 400 else { return false }
            let text = (error ?? "").lowercased()
            return !(text.contains("expired nonce") || text.contains("required") || text.contains("invalid json"))
        case .network, .keyGeneration:
            return false
        }
    }

    /// Whether the failure counts toward the backoff. A device with no network at all reached nobody, so it
    /// doesn't make the next try wait (the venue's signal comes back); everything else does.
    static func countsTowardBackoff(_ failure: Failure) -> Bool {
        if case .network(offline: true) = failure { return false }
        return true
    }
}

// MARK: - Join errors (API-025)

/// What the launch screen says when joining fails with an answer from the server. An unpaid event's free
/// limit answers `409 {"error": "event_full_free", "message": …}`; the message is written for attendees, so
/// it is shown as is (trimmed, ≤ 300 characters). Nil = the app's own text for that status. Android:
/// `domain/JoinErrors.kt`, the same cases.
enum JoinErrors {
    static let fullFallback = "This event is full for now. Ask the organizer, then try again."

    static func message(code: Int, error: String?, serverMessage: String?) -> String? {
        guard code == 409, error == "event_full_free" else { return nil }
        let trimmed = serverMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? fullFallback : String(trimmed.prefix(300))
    }
}
