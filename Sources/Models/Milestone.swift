//
//  Milestone.swift
//  TextWarden
//
//  Milestone definitions for donation prompts
//

import Combine
import Foundation

/// Types of milestones that can be reached
enum MilestoneType: String, Codable, CaseIterable {
    case activeDays = "active_days"
    case appliedFixes = "applied_fixes"
    case styleSuggestions = "style_suggestions"

    var emoji: String {
        switch self {
        case .activeDays: "📅"
        case .appliedFixes: "✨"
        case .styleSuggestions: "🎨"
        }
    }

    var label: String {
        switch self {
        case .activeDays: DisplayLanguage.formatted("Active Days")
        case .appliedFixes: DisplayLanguage.formatted("Fixes Applied")
        case .styleSuggestions: DisplayLanguage.formatted("Style Improvements")
        }
    }

    var thresholds: [Int] {
        switch self {
        case .activeDays: [30, 90, 365]
        case .appliedFixes: [100, 500, 1000]
        case .styleSuggestions: [50, 200]
        }
    }
}

/// A specific milestone that can be achieved
struct Milestone: Codable, Hashable, Identifiable {
    let type: MilestoneType
    let threshold: Int

    var id: String {
        "\(type.rawValue)_\(threshold)"
    }

    var emoji: String {
        type.emoji
    }

    var celebrationEmoji: String {
        switch threshold {
        case 1 ... 10: "🎉"
        case 11 ... 50: "🏆"
        case 51 ... 100: "⭐"
        case 101 ... 500: "🌟"
        default: "🚀"
        }
    }

    /// User-friendly message for this milestone
    var message: String {
        switch type {
        case .activeDays:
            switch threshold {
            case 30: DisplayLanguage.formatted("A full month of polished prose!")
            case 90: DisplayLanguage.formatted("Three months of writing excellence!")
            case 365: DisplayLanguage.formatted("A whole year of flawless writing!")
            default: DisplayLanguage.formatted("\(threshold) days of great writing!")
            }
        case .appliedFixes:
            switch threshold {
            case 100: DisplayLanguage.formatted("100 errors fixed!")
            case 500: DisplayLanguage.formatted("500 corrections made!")
            case 1000: DisplayLanguage.formatted("1,000 improvements applied!")
            default: DisplayLanguage.formatted("\(threshold) fixes applied!")
            }
        case .styleSuggestions:
            switch threshold {
            case 50: DisplayLanguage.formatted("50 clearer sentences!")
            case 200: DisplayLanguage.formatted("200 polished phrases!")
            default: DisplayLanguage.formatted("\(threshold) style enhancements!")
            }
        }
    }

    /// Headline for the celebration card
    var headline: String {
        switch threshold {
        case 1 ... 25: DisplayLanguage.formatted("Great Start!")
        case 26 ... 100: DisplayLanguage.formatted("Impressive Progress!")
        case 101 ... 500: DisplayLanguage.formatted("Amazing Achievement!")
        default: DisplayLanguage.formatted("Legendary Milestone!")
        }
    }
}

/// Manages milestone detection and tracking
@MainActor
class MilestoneManager: ObservableObject {
    static let shared = MilestoneManager(preferences: .shared, statistics: .shared)

    private let preferences: UserPreferences
    private let statistics: UserStatistics

    @Published var pendingMilestone: Milestone?

    private init(preferences: UserPreferences, statistics: UserStatistics) {
        self.preferences = preferences
        self.statistics = statistics
    }

    /// Check for any milestones that should be shown
    /// Returns the highest priority unshown milestone, if any
    func checkForMilestones() -> Milestone? {
        // Don't show if user has permanently disabled milestones
        guard !preferences.milestonesDisabled else {
            return nil
        }

        var highestMilestone: Milestone?

        for type in MilestoneType.allCases {
            let currentValue = currentValue(for: type)
            let shownMilestones = preferences.shownMilestones

            for threshold in type.thresholds {
                if currentValue >= threshold {
                    let milestone = Milestone(type: type, threshold: threshold)
                    if !shownMilestones.contains(milestone.id) {
                        // Prefer higher thresholds and more impressive milestones
                        if highestMilestone == nil || threshold > highestMilestone!.threshold {
                            highestMilestone = milestone
                        }
                    }
                }
            }
        }

        pendingMilestone = highestMilestone
        return highestMilestone
    }

    /// Create a sample milestone for troubleshooting/preview purposes
    /// Returns a milestone that can be shown regardless of actual user statistics
    func createPreviewMilestone() -> Milestone {
        // Use the first threshold of applied fixes as a representative milestone
        Milestone(type: .appliedFixes, threshold: 100)
    }

    /// Get current value for a milestone type
    private func currentValue(for type: MilestoneType) -> Int {
        switch type {
        case .activeDays:
            statistics.activeDays.count
        case .appliedFixes:
            statistics.suggestionsApplied
        case .styleSuggestions:
            statistics.styleSuggestionsAccepted
        }
    }

    /// Mark a milestone as shown (won't be shown again)
    func markMilestoneShown(_ milestone: Milestone) {
        preferences.shownMilestones.insert(milestone.id)
        if pendingMilestone?.id == milestone.id {
            pendingMilestone = nil
        }
        Logger.info("Milestone marked as shown: \(milestone.id)", category: Logger.general)
    }

    /// Clear pending milestone without marking as shown (user dismissed)
    func dismissPendingMilestone() {
        if let milestone = pendingMilestone {
            markMilestoneShown(milestone)
        }
    }

    /// Permanently disable all milestone prompts
    func disableMilestonesForever() {
        preferences.milestonesDisabled = true
        pendingMilestone = nil
        Logger.info("Milestones permanently disabled by user", category: Logger.general)
    }
}
