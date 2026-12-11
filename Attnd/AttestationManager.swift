// AttestationManager.swift
// Attnd
//
// Handles Apple App Attest: generates a device key, fetches a server nonce,
// attests the key, and exchanges it for a short-lived JWT that is then
// stored in the Keychain and used as the Authorization token for all API calls.
//
// The manager is an `actor` so concurrent token() calls are naturally serialised —
// only one attestation flow runs at a time even if the first API calls race.
//
// Failures (NetworkPolicy.swift): the key is thrown away only when it's invalid (`DCError.invalidKey`, or the
// server rejecting the attestation object), never on network, rate-limit or server trouble; after a failure no
// new attestation starts for 10 min, doubling to 1 h (`AttestBackoff`). A 401 drops the JWT but never shortens
// the wait; only a success resets it. Requests meanwhile go out with the static key (none in Release).
//
// Simulator / macOS support: DCAppAttestService.isSupported returns false on
// simulators and macOS targets. In that case, token() returns nil and APIClient
// falls back to the static ATTND_API_KEY from Info.plist.

import CryptoKit
import DeviceCheck
import Foundation

// MARK: - Errors

enum AttestationManagerError: LocalizedError {
    case notSupported
    case keyGenerationFailed(String)
    case attestationFailed(String)
    case networkError(String)
    /// A recent attestation failed; the next one may start in this many seconds (`AttestBackoff`).
    case backingOff(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .notSupported:
            return "App Attest is not supported on this device."
        case .keyGenerationFailed(let msg):
            return "Key generation failed: \(msg)"
        case .attestationFailed(let msg):
            return "Attestation failed: \(msg)"
        case .networkError(let msg):
            return "Network error during attestation: \(msg)"
        case .backingOff(let seconds):
            return "Attestation failed recently; next try in \(Int(seconds.rounded())) s."
        }
    }
}

// MARK: - AttestationManager

actor AttestationManager {

    static let shared = AttestationManager()

    // MARK: Private constants

    private let attestBaseURL = "https://\(APIClient.serverHost)/api/v1/attest"

    // The persisted App Attest key id: `Preferences.attestKeyId`.

    // Keychain key for the JWT
    private let jwtKeychainKey = "com.arcu.attnd.attest.jwt"

    // Re-use inflight attestation instead of starting a second one in parallel
    private var inflightTask: Task<String, Error>?

    /// Failed attestations in a row (in memory; a relaunch tries again at once).
    private var backoff = AttestBackoff()

    // MARK: - Public API

    /// Whether this device supports App Attest. False on simulators and macOS.
    /// Read once per run (it never changes while the app runs; ~5 ms each time on the main thread).
    nonisolated var isSupported: Bool { Self.supported }
    nonisolated private static let supported = DCAppAttestService.shared.isSupported

    /// Returns a valid JWT.
    /// - If a non-expired token is already stored, returns it immediately.
    /// - Otherwise runs the full attestation flow (once, even if called concurrently).
    /// - Returns nil if App Attest is not supported on this device.
    func token() async throws -> String? {
        guard isSupported else { return nil }

        // Fast path — cached, non-expired token
        if let cached = cachedToken() { return cached }

        // Coalesce concurrent callers onto the same task
        if let existing = inflightTask {
            return try await existing.value
        }

        // A recent failure: wait it out (callers fall back to the static key).
        let now = Date.now
        guard backoff.mayAttest(at: now) else {
            throw AttestationManagerError.backingOff(backoff.remaining(at: now))
        }

        let task = Task<String, Error> {
            let started = ContinuousClock.now
            AppLog.info(.authAttestStarted, "App Attest", ["kind": "app_attest"])
            do {
                let t = try await self.attest()
                self.inflightTask = nil
                self.backoff.recordSuccess()
                let ms = (ContinuousClock.now - started).wholeMilliseconds
                AppLog.info(.authAttestFinished, "App Attest token in \(ms) ms", ["kind": "app_attest", "ms": .int(ms), "ok": true])
                return t
            } catch {
                self.inflightTask = nil
                let failure = (error as? AttestFlowError)?.failure ?? .network(offline: false)
                if AttestKeyPolicy.countsTowardBackoff(failure) { self.backoff.recordFailure(at: .now) }
                let underlying = (error as? AttestFlowError)?.underlying ?? error
                let ns = underlying as NSError
                var fields: LogFields = [
                    "kind": "app_attest", "error": .string(String(describing: underlying).prefix(120).description),
                    "domain": .string(ns.domain), "code": .int(ns.code),
                    "retry_after_s": .int(Int(self.backoff.remaining(at: .now).rounded())),
                ]
                if case .server(let status, _) = failure { fields["status"] = .int(status) }
                AppLog.warning(.authAttestFailed, "App Attest failed", fields)
                throw (error as? AttestFlowError)?.error ?? error
            }
        }
        inflightTask = task
        return try await task.value
    }

    /// Force-clears the stored JWT so the next `token()` re-attests.
    /// Call this after receiving a 401 from the API. The backoff stays: returns false while it runs (no
    /// fresh token can come now, so the caller shouldn't retry the request).
    @discardableResult
    func invalidateToken() -> Bool {
        AppLog.info(.authTokenExpired, "401: attestation token cleared", ["reason": "401"])
        KeychainHelper.delete(key: jwtKeychainKey)
        inflightTask = nil
        return !isSupported || backoff.mayAttest(at: .now)
    }

    /// Drops the stored JWT before switching servers (each server signs its own tokens).
    func clearToken() {
        KeychainHelper.delete(key: jwtKeychainKey)
        inflightTask = nil
    }

    /// Eagerly start attestation in the background so the first API call is instant.
    /// Errors are silently ignored — the API call will retry.
    nonisolated func warmup() {
        Task { _ = try? await self.token() }
    }

    // MARK: - Attestation Flow

    private func attest() async throws -> String {
        // Step 1 — get or generate key
        var keyId = try await resolvedKeyId()

        // Step 2 — fetch a server nonce
        let nonce = try await fetchNonce()

        // Step 3 — compute clientDataHash = SHA-256(nonce)
        let nonceData = Data(nonce.utf8)
        let clientDataHash = Data(SHA256.hash(data: nonceData))

        // Step 4 — call DCAppAttestService.attestKey. An invalid key (unknown to the Secure Enclave, or one
        // Apple won't attest again) is replaced once at once; any other error keeps it for the next try.
        let attestationData: Data
        do {
            attestationData = try await attestKey(keyId, clientDataHash: clientDataHash)
        } catch let error as AttestFlowError where error.failure == .attestKey(invalidKey: true) {
            Preferences.attestKeyId = nil
            keyId = try await resolvedKeyId()
            do {
                attestationData = try await attestKey(keyId, clientDataHash: clientDataHash)
            } catch let retry as AttestFlowError {
                if AttestKeyPolicy.discardsKey(after: retry.failure) { Preferences.attestKeyId = nil }
                throw retry
            }
        }

        // Step 5 — exchange with our backend for a JWT
        let jwt: String
        do {
            jwt = try await sendAttestation(
                keyId: keyId,
                attestation: attestationData.base64EncodedString(),
                nonce: nonce
            )
        } catch let error as AttestFlowError {
            if AttestKeyPolicy.discardsKey(after: error.failure) { Preferences.attestKeyId = nil }
            throw error
        }

        KeychainHelper.save(key: jwtKeychainKey, value: jwt)
        return jwt
    }

    private func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
        do {
            return try await DCAppAttestService.shared.attestKey(keyId, clientDataHash: clientDataHash)
        } catch {
            let invalidKey = (error as? DCError)?.code == .invalidKey
            throw AttestFlowError(.attestKey(invalidKey: invalidKey),
                                  AttestationManagerError.attestationFailed(error.localizedDescription), cause: error)
        }
    }

    private func resolvedKeyId() async throws -> String {
        if let stored = Preferences.attestKeyId {
            return stored
        }
        do {
            let newKeyId = try await DCAppAttestService.shared.generateKey()
            Preferences.attestKeyId = newKeyId
            return newKeyId
        } catch {
            throw AttestFlowError(.keyGeneration, AttestationManagerError.keyGenerationFailed(error.localizedDescription),
                                  cause: error)
        }
    }

    // MARK: - Network helpers

    private func fetchNonce() async throws -> String {
        guard let url = URL(string: "\(attestBaseURL)/nonce/") else {
            throw AttestationManagerError.networkError("Invalid nonce URL")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(from: url)
        } catch {
            throw AttestFlowError(.network(offline: Self.isOffline(error)),
                                  AttestationManagerError.networkError(error.localizedDescription), cause: error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard
            status == 200,
            let json = try? JSONDecoder().decode([String: String].self, from: data),
            let nonce = json["nonce"]
        else {
            let error = AttestationManagerError.networkError(status == 200 ? "Malformed nonce response" : "Nonce: HTTP \(status)")
            throw AttestFlowError(.server(status: status, error: nil), error)
        }
        return nonce
    }

    private func sendAttestation(keyId: String, attestation: String, nonce: String) async throws -> String {
        guard let url = URL(string: "\(attestBaseURL)/ios/") else {
            throw AttestationManagerError.networkError("Invalid attestation URL")
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: String] = [
            "key_id": keyId,
            "attestation": attestation,
            "nonce": nonce,
        ]
        req.httpBody = try? JSONEncoder().encode(body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw AttestFlowError(.network(offline: Self.isOffline(error)),
                                  AttestationManagerError.networkError(error.localizedDescription), cause: error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let serverMsg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw AttestFlowError(.server(status: status, error: serverMsg),
                                  AttestationManagerError.attestationFailed(serverMsg ?? "Attestation rejected (\(status))"))
        }
        guard
            let json = try? JSONDecoder().decode([String: String].self, from: data),
            let jwt = json["token"]
        else {
            throw AttestFlowError(.network(offline: false), AttestationManagerError.attestationFailed("No token in server response"))
        }
        return jwt
    }

    /// The device has no network at all (nothing reached a server): doesn't count toward the backoff.
    private static func isOffline(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(code)
    }

    // MARK: - Token expiry

    /// Returns the stored JWT if it is valid and not within 60 s of expiry.
    private func cachedToken() -> String? {
        guard let jwt = KeychainHelper.read(key: jwtKeychainKey) else { return nil }
        return isJWTValid(jwt) ? jwt : nil
    }

    /// Decode the JWT payload (without signature verification) and check `exp`.
    private func isJWTValid(_ jwt: String) -> Bool {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return false }

        // Base64url → base64 padding
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem != 0 { b64 += String(repeating: "=", count: 4 - rem) }

        guard
            let data = Data(base64Encoded: b64),
            let payload = try? JSONDecoder().decode(JWTPayloadPeek.self, from: data)
        else { return false }

        // Treat as expired 60 s early to handle clock skew and propagation lag
        return Date().timeIntervalSince1970 < Double(payload.exp) - 60
    }
}

// MARK: - Helpers

private struct JWTPayloadPeek: Decodable {
    let exp: Int
}

/// A failed attestation step: what `AttestKeyPolicy` decides on, and the error callers see.
private struct AttestFlowError: Error {
    let failure: AttestKeyPolicy.Failure
    let error: AttestationManagerError
    /// The system's own error (logged with its domain and code), when there was one.
    let cause: Error?

    init(_ failure: AttestKeyPolicy.Failure, _ error: AttestationManagerError, cause: Error? = nil) {
        self.failure = failure
        self.error = error
        self.cause = cause
    }

    /// What's logged and thrown on: the system's error when there is one, else ours.
    var underlying: Error { cause ?? error }
}
