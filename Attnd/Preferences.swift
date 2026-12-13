// Preferences.swift
// Attnd (app and App Clip; Foundation only)
//
// The storage layer's small device keys (docs/storage.md): the UserDefaults values that belong to no
// event and to no AppState property: the server switch, App Attest's key id, the logging state, the
// Live Activity's scheduled starts, the old-shortcuts build marker, the debug-region flag and the journey's device prefix. One typed
// accessor per key, under the key older builds already used (nothing to migrate). AppState and
// PlanStore keep their own keys; the Keychain is KeychainHelper. A nil value removes the key.

import Foundation

enum Preferences {
    private static var defaults: UserDefaults { .standard }

    private static func store(_ value: Any?, _ key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: Server switch (`ServerSwitch`, test installs only)

    /// The server chosen in Options (`ServerSwitch.Choice` raw value); applies at the next launch.
    static var serverChoice: String? {
        get { defaults.string(forKey: "pref.serverChoice") }
        set { store(newValue, "pref.serverChoice") }
    }

    // MARK: App Attest (`AttestationManager`; its JWT is in the Keychain)

    /// The App Attest key id this install generated (nil: none yet, or it was invalid and cleared).
    static var attestKeyId: String? {
        get { defaults.string(forKey: "com.arcu.attnd.attest.keyId") }
        set { store(newValue, "com.arcu.attnd.attest.keyId") }
    }

    // MARK: Launch (`AppDelegate`)

    /// The build that last removed older builds' shortcuts, Spotlight items and user activities.
    static var oldShortcutsRemovedBuild: String? {
        get { defaults.string(forKey: "pref.oldShortcutsRemovedBuild") }
        set { store(newValue, "pref.oldShortcutsRemovedBuild") }
    }

    /// Debug builds: draw the reserved regions (`ReservedRegionDebug`; the launch argument
    /// `-AttndDebugRegions YES` sets it for the run).
    static var debugRegions: Bool {
        defaults.bool(forKey: "AttndDebugRegions")
    }

    // MARK: Customer journey (`JourneyProbe`, Debug / Dev builds only)

    /// The journey run's device prefix (`ci-journey-<run>-`): the runner's launch argument
    /// `-AttndJourneyDevicePrefix`, stored under the same key so a later launch by a link stays in the journey.
    static var journeyDevicePrefix: String? {
        get { defaults.string(forKey: "AttndJourneyDevicePrefix") }
        set { store(newValue, "AttndJourneyDevicePrefix") }
    }

    /// An attended journey run's attend token (`AttendedJourney`, dev server builds only): set by a join link's
    /// `?journey=` parameter; the phone posts its `device.…` marks with it.
    static var journeyAttendToken: String? {
        get { defaults.string(forKey: "pref.journeyAttend") }
        set { store(newValue, "pref.journeyAttend") }
    }

    // MARK: Live Activity (`LiveFollowController`)

    /// Activity id → scheduled start (seconds since 1970) of pending (scheduled) Live Activities.
    static var liveActivityScheduledStarts: [String: Double] {
        get { defaults.dictionary(forKey: "pref.liveActivity.scheduledStarts") as? [String: Double] ?? [:] }
        set { store(newValue, "pref.liveActivity.scheduledStarts") }
    }

    // MARK: Logging (`LogCore` in AppLog.swift)

    /// This month's anonymous id and the month it was made in ("2026-12").
    static var logAnonId: String? {
        get { defaults.string(forKey: "log.anon.id") }
        set { store(newValue, "log.anon.id") }
    }

    static var logAnonMonth: String? {
        get { defaults.string(forKey: "log.anon.month") }
        set { store(newValue, "log.anon.month") }
    }

    /// When the last error uploads were sent (seconds since 1970; the hourly budget).
    static var logErrorUploads: [Double] {
        get { defaults.array(forKey: "log.errorUploads") as? [Double] ?? [] }
        set { store(newValue, "log.errorUploads") }
    }

    /// Dev builds: the install's debug code.
    static var logDevCode: String? {
        get { defaults.string(forKey: "log.devCode") }
        set { store(newValue, "log.devCode") }
    }

    /// Production debug mode: its code, when it ends and when it started (seconds since 1970).
    static var logDebugCode: String? {
        get { defaults.string(forKey: "log.debugMode.code") }
        set { store(newValue, "log.debugMode.code") }
    }

    static var logDebugUntil: Double? {
        get { defaults.object(forKey: "log.debugMode.until") as? Double }
        set { store(newValue, "log.debugMode.until") }
    }

    static var logDebugSince: Double? {
        get { defaults.object(forKey: "log.debugMode.since") as? Double }
        set { store(newValue, "log.debugMode.since") }
    }

    /// The last uploaded log `seq`.
    static var logUploadCursor: Int {
        get { defaults.integer(forKey: "log.upload.cursor") }
        set { defaults.set(newValue, forKey: "log.upload.cursor") }
    }
}
