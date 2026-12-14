#!/usr/bin/env bash
# Runs the pure-Swift logic tests on Linux (Docker image swift:6.1), without Xcode or a Mac.
#
#   scripts/linux_harness.sh                               # the default test files below
#   scripts/linux_harness.sh AssistantEvalTests            # a --filter for swift test
#   ATTND_ASSISTANT_EVAL=router scripts/linux_harness.sh AssistantEvalTests   # + the full router eval
#
# It copies every Attnd/*.swift that imports only Foundation into build/linux-harness/ (a SwiftPM
# package), adds stand-ins for the few Apple-only pieces they touch (SHA256 (a real one), CFBoolean, and
# ISODate / EventTimeFormat / HexColor cut from Helpers.swift), and the test files in TESTS.
# Reports of the eval land in build/assistant-eval/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PKG="$ROOT/build/linux-harness"
TESTS=(PlannerFixture AssistantFixture AssistantRouterTests ConversationContextTests PlanProposalTests
       AssistantFlowTests MyScheduleTests LiveFollowTests AssistantBlocksTests AssistantExtrasTests PlanEditingTests PlanRequestTests PlannerTests
       ComponentTests CountdownTextTests AssistantEvalData AssistantEval AssistantEvalTests LogCatalogueTests JourneyProbeTests
       NetworkPolicyTests AnswerReportTests TabLayoutTests AssistantOpenTests EventLinksTests)
[[ -n "${HARNESS_TESTS:-}" ]] && read -r -a TESTS <<< "$HARNESS_TESTS"
APPLE='^import (SwiftUI|UIKit|MapKit|CoreLocation|ActivityKit|AppIntents|FoundationModels|MetricKit|Security|CryptoKit|Network|os|Observation|DeviceCheck|WebKit|VisionKit|Vision|ImageIO|UserNotifications|CoreSpotlight|CoreImage|UniformTypeIdentifiers)$'
SKIP=(APIClient.swift Diagnostics.swift Helpers.swift)
# Copied without `import ActivityKit` (an `ActivityAttributes` stand-in below), so LiveFollowLogic compiles.
ACTIVITYKIT=(LiveActivityModel.swift)

rm -rf "$PKG" && mkdir -p "$PKG/Sources/Attnd" "$PKG/Tests/AttndTests" "$ROOT/build/assistant-eval"
for f in "$ROOT"/Attnd/*.swift; do
  name="$(basename "$f")"
  [[ " ${SKIP[*]} " == *" $name "* ]] && continue
  if [[ " ${ACTIVITYKIT[*]} " == *" $name "* ]]; then
    sed '/^import ActivityKit$/d' "$f" > "$PKG/Sources/Attnd/$name"
    continue
  fi
  grep -qE "$APPLE" "$f" && continue
  sed '/^import CoreGraphics$/d' "$f" > "$PKG/Sources/Attnd/$name"
done
{
  echo 'import Foundation'
  echo '// Linux harness only: stand-ins for Apple-only APIs the pure files touch.'
  echo 'func CFGetTypeID(_ n: NSNumber) -> Int { String(cString: n.objCType) == "c" ? 1 : 0 }'
  echo 'func CFBooleanGetTypeID() -> Int { 1 }'
  echo 'protocol ActivityAttributes: Decodable, Encodable { associatedtype ContentState: Codable & Hashable }'
  # AppLog.swift (os, Network) isn't compiled here: a silent facade with the same signatures.
  echo 'enum AppLog {'
  echo '  static func log(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {}'
  echo '  static func log(_ level: LogLevel, _ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {}'
  for level in trace debug info notice warning error fault; do
    echo "  static func $level(_ event: LogEvent, _ msg: @autoclosure () -> String = \"\", _ fields: @autoclosure () -> LogFields = [:]) {}"
  done
  echo '  static func caught(_ error: Error, _ cat: LogCategory, _ context: String, level: LogLevel = .error, _ fields: @autoclosure () -> LogFields = [:]) {}'
  echo '}'
  # APIClient.swift (Security, Network) isn't compiled here: what JourneyProbe touches, inert.
  echo 'enum ServerSwitch { static let productionHost = "attnd.app" }'
  echo 'final class APIClient: Sendable {'
  echo '  static let serverHost = ServerSwitch.productionHost'
  echo '  static let shared = APIClient()'
  echo '  func postJourneyMark(attendToken: String, step: String, detail: [String: String]) async -> Int { 0 }'
  echo '}'
  awk '/^\/\/ MARK: - ISO 8601 parsing/{on=1} /^\/\/ MARK: - Deep links/{on=0} on' "$ROOT/Attnd/Helpers.swift"
} > "$PKG/Sources/Attnd/LinuxShims.swift"
# A real SHA-256 (CryptoKit is Apple-only), so hashes such as API-036 link_tap details match the app's.
cat > "$PKG/Sources/Attnd/LinuxSHA256.swift" <<'SWIFT'
import Foundation
enum SHA256 {
  private static let k: [UInt32] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
    0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
    0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
  static func hash(data: Data) -> [UInt8] {
    var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    var m = [UInt8](data)
    let bits = UInt64(m.count) * 8
    m.append(0x80)
    while m.count % 64 != 56 { m.append(0) }
    for i in (0..<8).reversed() { m.append(UInt8(truncatingIfNeeded: bits >> (UInt64(i) * 8))) }
    func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
    for chunk in stride(from: 0, to: m.count, by: 64) {
      var w = [UInt32](repeating: 0, count: 64)
      for i in 0..<16 {
        let j = chunk + i * 4
        w[i] = UInt32(m[j]) << 24 | UInt32(m[j + 1]) << 16 | UInt32(m[j + 2]) << 8 | UInt32(m[j + 3])
      }
      for i in 16..<64 {
        let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
        let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
        w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
      }
      var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
      for i in 0..<64 {
        let t1 = hh &+ (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) &+ ((e & f) ^ (~e & g)) &+ k[i] &+ w[i]
        let t2 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) &+ ((a & b) ^ (a & c) ^ (b & c))
        hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
      }
      h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d; h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
    }
    return h.flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v >> (24 - UInt32($0) * 8)) } }
  }
}
SWIFT
for t in "${TESTS[@]}"; do cp "$ROOT/AttndTests/$t.swift" "$PKG/Tests/AttndTests/"; done
# Data for LogCatalogueTests: the catalogue JSON and the app's sources (scanned, not compiled).
cp -R "$ROOT/AttndTests/Resources" "$PKG/Tests/AttndTests/Resources"
mkdir -p "$PKG/Tests/AttndTests/AppSources" && cp "$ROOT"/Attnd/*.swift "$PKG/Tests/AttndTests/AppSources/"
cat > "$PKG/Package.swift" <<'SWIFT'
// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "Attnd", targets: [
  .target(name: "Attnd", swiftSettings: [.swiftLanguageMode(.v6)]),
  .testTarget(name: "AttndTests", dependencies: ["Attnd"], exclude: ["Resources", "AppSources"],
              swiftSettings: [.swiftLanguageMode(.v6)]),
])
SWIFT
FILTER=()
[[ $# -gt 0 ]] && FILTER=(--filter "$1")
docker run --rm -v "$PKG:/p" -v "$ROOT/build/assistant-eval:/out" -w /p \
  -e ATTND_ASSISTANT_EVAL="${ATTND_ASSISTANT_EVAL:-}" -e ATTND_ASSISTANT_EVAL_ONLY="${ATTND_ASSISTANT_EVAL_ONLY:-}" \
  -e ATTND_ASSISTANT_EVAL_OUT=/out swift:6.1 swift test "${FILTER[@]}"
