// OnboardingView.swift
// Attnd (app and App Clip)
//
// The onboarding cards (shared spec §7): shown once after the first join on this device
// (AppState.pendingTour → ContentView), skippable, and again from Options → Tour. Never in
// screenshot mode.
//
//   1. What you can do: map, schedule, live updates, search, hearts.
//   2. Location: walk times, the compass arrow, what's nearby → the permission prompt.
//   3. Notifications: set-time changes and reminders for hearts → the prompt.
//   4. "Plan your day", only when Apple Intelligence's on-device model is available
//      (`AppState.modelReady`; app and App Clip): example requests built from this
//      event's tags (`PlanRequest.examples`, the same as Android's). A plan chip makes the plan
//      and opens the plan page (spec §6); the question chip opens the plan page and asks it.

import CoreLocation
import SwiftUI

// MARK: - Cards

struct OnboardingView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var page = 0
    @State private var locationAllowed = false
    @State private var isAskingLocation = false
    @State private var isAskingNotifications = false
    @State private var locationPermission = LocationPermissionManager()

    private enum Card: Hashable {
        case intro, welcome, location, notifications, lockScreen, plan
    }

    /// The organizer's choice (API-027 `onboarding`: which cards, their order, the welcome card),
    /// else the built-in cards. The plan card needs the on-device model either way.
    private var serverLayout: OnboardingLayout? { OnboardingLayout.of(appState.layoutSections(.onboarding)) }

    /// API-034: no Location card (and no map line on the intro) when the event has no map.
    private var cards: [Card] {
        guard let layout = serverLayout else {
            var cards: [Card] = appState.hasMap ? [.intro, .location, .notifications] : [.intro, .notifications]
            if hasPlanCard { cards.append(.plan) }
            return cards
        }
        let mapped: [Card] = layout.cards.compactMap { card in
            switch card {
            case .intro: return .intro
            case .welcome: return .welcome
            case .location: return appState.hasMap ? .location : nil
            case .notifications: return .notifications
            case .lockScreen: return .lockScreen
            case .plan: return hasPlanCard ? .plan : nil
            }
        }
        return mapped.isEmpty ? [.intro] : mapped
    }

    private var hasPlanCard: Bool {
        return AppState.modelReady && !examples.isEmpty
    }

    private var examples: [PlanExample] {
        appState.currentBundle.map { PlanRequest.examples($0, now: .now) } ?? []
    }

    var body: some View {
        let cards = self.cards
        NavigationStack {
            TabView(selection: $page) {
                ForEach(Array(cards.enumerated()), id: \.element) { index, card in
                    ScrollView {
                        cardView(card)
                            .frame(maxWidth: 520)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .safeAreaInset(edge: .bottom) {
                Button {
                    if page < cards.count - 1 {
                        withAnimation { page += 1 }
                    } else {
                        dismiss()
                    }
                } label: {
                    Text(page < cards.count - 1 ? "Next" : "Done")
                        .frame(maxWidth: 320)
                }
                .buttonStyle(.glassProminent)
                .onTintForeground()
                .controlSize(.large)
                .padding(.bottom, 12)
            }
            .navigationTitle(appState.currentEvent?.name ?? "Welcome")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip", systemImage: "xmark", role: .close) {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
        .onAppear {
            // Seen (or skipped) once: not shown again by itself.
            appState.markTourSeen()
            locationAllowed = Self.hasLocationPermission
        }
    }

    @ViewBuilder
    private func cardView(_ card: Card) -> some View {
        switch card {
        case .welcome:
            let layout = serverLayout
            VStack(alignment: .leading, spacing: 16) {
                if let image = layout?.welcomeImage {
                    CachedImage(url: image) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { _ in
                        Color(.systemGray6)
                    }
                    .frame(height: 180)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .accessibilityHidden(true)
                }
                Text(layout?.welcomeTitle ?? appState.currentEvent?.name ?? "Welcome")
                    .font(.title.bold())
                if let text = layout?.welcomeText {
                    Text(text)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .lockScreen:
            CardLayout(systemImage: "lock.iphone", title: "Follow on your Lock Screen") {
                Text("See what's on now and next, with a countdown and the walk, without opening the app.")
                    .foregroundStyle(.secondary)
                if appState.followsOnLockScreen {
                    Label("On your Lock Screen", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button {
                        appState.setFollowOnLockScreen(true)
                    } label: {
                        Label("Follow on Lock Screen", systemImage: "lock.iphone")
                    }
                    .buttonStyle(.bordered)
                }
            }
        case .intro:
            CardLayout(systemImage: "sparkles", title: "Your event, in your pocket") {
                if appState.hasMap {
                    FeatureRow(systemImage: "map", text: "Find every stage, stand and place on the map.")
                }
                FeatureRow(systemImage: "calendar", text: "See what's on now and next, with live countdowns.")
                FeatureRow(systemImage: "bell", text: "Get the organizers' updates the moment they're sent.")
                FeatureRow(systemImage: "magnifyingglass", text: "Search everything with the button in the corner.")
                FeatureRow(systemImage: "heart", text: "Tap the heart on what you don't want to miss: it goes in your schedule, and you can follow it on your Lock Screen.")
            }
        case .location:
            CardLayout(systemImage: "location.north.line", title: "Find your way") {
                Text("With your location, Attnd shows how far each place is, which way to go and how long the walk takes. It stays on your iPhone.")
                    .foregroundStyle(.secondary)
                if locationAllowed {
                    Label("Location is on", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button {
                        Task {
                            isAskingLocation = true
                            _ = await locationPermission.requestLocation()
                            locationAllowed = Self.hasLocationPermission
                            isAskingLocation = false
                        }
                    } label: {
                        Label("Allow Location", systemImage: "location")
                    }
                    .buttonStyle(.glass)
                    .disabled(isAskingLocation)
                }
            }
        case .notifications:
            CardLayout(systemImage: "bell.badge", title: "Don't miss a change") {
                Text("Get set-time changes and urgent news from the organizers, and a reminder 15 minutes before anything in your schedule.")
                    .foregroundStyle(.secondary)
                if appState.notificationsEnabled {
                    Label("Notifications are on", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button {
                        Task {
                            isAskingNotifications = true
                            _ = await appState.setNotificationsEnabled(true)
                            isAskingNotifications = false
                        }
                    } label: {
                        Label("Turn On Notifications", systemImage: "bell")
                    }
                    .buttonStyle(.glass)
                    .disabled(isAskingNotifications)
                }
            }
        case .plan:
            planCard
        }
    }

    @ViewBuilder
    private var planCard: some View {
        CardLayout(systemImage: "wand.and.stars", title: "Plan your day") {
            Text("Say what you'd like in your own words. Apple Intelligence suggests what to add to your schedule, on your iPhone, from the event's schedule, what you already picked and walking times.")
                .foregroundStyle(.secondary)
            ForEach(examples) { example in
                Button {
                    // Both open the plan page (replacing this sheet): a plan is made, the question asked.
                    appState.useExample(example)
                } label: {
                    Label(example.text, systemImage: example.isPlan ? "sparkles" : "bubble.left")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private static var hasLocationPermission: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .authorizedWhenInUse || status == .authorizedAlways
    }
}

private struct CardLayout<Content: View>: View {
    let systemImage: String
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FeatureRow: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
        }
    }
}
