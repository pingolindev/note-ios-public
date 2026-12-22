// Copyright (c) 2026 Pingolin LLC
//
// This file is part of Pingolin Note.
//
// Pingolin Note is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Pingolin Note is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Pingolin Note. If not, see <https://www.gnu.org/licenses/>.

import Foundation
import StoreKit
import UIKit
#if canImport(DeclaredAgeRange)
import DeclaredAgeRange
#endif
#if canImport(PermissionKit)
import PermissionKit
#endif

/// The signed app transaction, and when this Apple Account first installed the
/// app (`AppTransaction.originalPurchaseDate`).
struct AppTransactionFacts {
    /// `jwsRepresentation`: auth verifies it and reads the ids itself.
    let jws: String
    let originalPurchaseDate: Date
}

/// A parent's answer to a significant change this app asked about.
struct ParentAnswer: Equatable {
    /// The change's description, as asked.
    let description: String
    let approved: Bool
}

/// The App Store's side of the checks, behind a protocol so the rules are
/// tested with a fake. Every call is made in the foreground, from a trigger of
/// the app's own scene; none from an extension, a background task or a timer.
@MainActor
protocol AgeRangeStore: AnyObject {
    /// Whether this iOS has the age features at all (26.2 and later). Before
    /// it, the age checks do nothing and write nothing.
    var supported: Bool { get }
    /// `isEligibleForAgeFeatures`: whether Apple says the age features apply
    /// to this person. Nil on an error (nothing is recorded for it).
    func isEligible() async -> Bool?
    /// `requestAgeRange(ageGates: 13, 16, 18, in:)` over the app's window: the
    /// group, a decline, or an error. Nil when it wasn't asked: no window in
    /// the foreground to ask over.
    func requestAgeRange() async -> StoreAgeRules.Answer?
    /// What `requiredRegulatoryFeatures` (iOS 26.4 and later) asks for a
    /// significant change; nil on an error, so nothing held is let go.
    func changeRule() async -> StoreAgeRules.ChangeRule?
    /// `AppTransaction.shared`, or nil when it can't be read now.
    func appTransaction() async -> AppTransactionFacts?
    /// Asks a parent to consent to a significant change (PermissionKit).
    /// Whether the question went out.
    func askParent(_ description: String) async -> Bool
    /// Apple's acknowledgment sheet for an adult. Whether it was shown and
    /// closed.
    func showAcknowledgment(_ description: String) async -> Bool
    /// Parents' answers to the questions this app asked, as they arrive.
    func parentAnswers() -> AsyncStream<ParentAnswer>
}

/// The app's frontmost window, for the store's sheets. Only a scene in the
/// foreground: nothing is asked from the background.
@MainActor
enum StoreAgePresenter {
    static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
    }

    static func frontmost() -> UIViewController? {
        guard let scene = activeScene() else { return nil }
        let window = scene.windows.first { $0.isKeyWindow } ?? scene.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

/// The App Store, through Declared Age Range, PermissionKit and StoreKit.
/// Nothing it learns is stored, sent or logged here: the answer goes back to
/// `StoreAgeCheck`, which drops it once used.
@MainActor
final class AppStoreAgeRange: AgeRangeStore {
    var supported: Bool {
        #if canImport(DeclaredAgeRange)
        if #available(iOS 26.2, *) { return true }
        #endif
        return false
    }

    func isEligible() async -> Bool? {
        #if canImport(DeclaredAgeRange)
        if #available(iOS 26.2, *) {
            return try? await AgeRangeService.shared.isEligibleForAgeFeatures
        }
        #endif
        return false
    }

    func requestAgeRange() async -> StoreAgeRules.Answer? {
        #if canImport(DeclaredAgeRange)
        if #available(iOS 26.2, *) {
            guard let presenter = StoreAgePresenter.frontmost() else { return nil }
            do {
                let response = try await AgeRangeService.shared.requestAgeRange(ageGates: 13, 16, 18, in: presenter)
                switch response {
                case .sharing(let range):
                    // The source (self, guardian, confirmed) doesn't change what the app does.
                    return .group(StoreAgeRules.storeGroup(lowerBound: range.lowerBound))
                case .declinedSharing:
                    return .declined
                @unknown default:
                    return .failed
                }
            } catch {
                // notAvailable, invalidRequest, declinedOnboarding, invalidAccount,
                // network: nothing recorded, and the next trigger asks again.
                return .failed
            }
        }
        #endif
        return .failed
    }

    func changeRule() async -> StoreAgeRules.ChangeRule? {
        #if canImport(DeclaredAgeRange)
        if #available(iOS 26.4, *) {
            guard let features = try? await AgeRangeService.shared.requiredRegulatoryFeatures else { return nil }
            if features.contains(.significantAppChangeRequiresParentalConsent) { return .parentalConsent }
            if features.contains(.significantAppChangeRequiresAdultNotification) { return .adultNotification }
        }
        #endif
        return .notRequired
    }

    /// How long the App Store gets to answer for the app transaction; past it,
    /// nothing waits on it and the next trigger asks again.
    static let appTransactionWait: TimeInterval = 30

    func appTransaction() async -> AppTransactionFacts? {
        let read: VerificationResult<AppTransaction>?? = await Self.answer(within: Self.appTransactionWait) {
            try? await AppTransaction.shared
        }
        guard let result = read ?? nil else { return nil }
        switch result {
        case .verified(let transaction):
            return AppTransactionFacts(jws: result.jwsRepresentation,
                                       originalPurchaseDate: transaction.originalPurchaseDate)
        case .unverified:
            // Its install date isn't taken: every change counts as after it,
            // so a parent is asked rather than never. auth verifies the
            // signature itself.
            return AppTransactionFacts(jws: result.jwsRepresentation, originalPurchaseDate: .distantPast)
        }
    }

    func askParent(_ description: String) async -> Bool {
        #if canImport(PermissionKit)
        if #available(iOS 26.2, *) {
            guard let presenter = StoreAgePresenter.frontmost() else { return false }
            let question = PermissionQuestion(significantAppUpdateTopic: SignificantAppUpdateTopic(description: description))
            do {
                try await AskCenter.shared.ask(question, in: presenter)
                return true
            } catch {
                return false
            }
        }
        #endif
        return false
    }

    func showAcknowledgment(_ description: String) async -> Bool {
        #if canImport(DeclaredAgeRange)
        if #available(iOS 26.4, *) {
            guard let scene = StoreAgePresenter.activeScene() else { return false }
            do {
                try await AgeRangeService.shared.showSignificantUpdateAcknowledgment(in: scene, updateDescription: description)
                return true
            } catch {
                return false
            }
        }
        #endif
        return false
    }

    /// `work`'s answer, or nil once `seconds` have passed, whichever is first.
    /// Not a task group, which would wait for a call that ignores cancellation.
    static func answer<T: Sendable>(within seconds: TimeInterval,
                                    _ work: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = ResumeOnce(continuation)
            Task { once.resume(await work()) }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                once.resume(nil)
            }
        }
    }

    /// Resumes its continuation once, from whichever side gets there first.
    private final class ResumeOnce<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }
        func resume(_ value: T?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }

    func parentAnswers() -> AsyncStream<ParentAnswer> {
        AsyncStream { continuation in
            #if canImport(PermissionKit)
            if #available(iOS 26.2, *) {
                let task = Task { @MainActor in
                    for await response in AskCenter.shared.responses(for: SignificantAppUpdateTopic.self) {
                        continuation.yield(ParentAnswer(description: response.question.topic.description,
                                                        approved: response.choice.answer == .approval))
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
                return
            }
            #endif
            continuation.finish()
        }
    }
}

#if DEBUG
/// The simulator's store (simulators can't answer Declared Age
/// Range), chosen by launch arguments in debug builds only, which
/// talk to the development servers (never an App Store build):
///
///   -StoreAgeFake under_13 | 13_15 | 16_17 | 18_plus | declined | error | ineligible
///   -StoreAgeChangeRule consent | notify
///   -StoreAgeInstalledAt 2026-01-01T00:00:00Z      (default: long ago)
///   -StoreAgeParentAnswer approve | decline        (six seconds after the ask)
///   -StoreAgeTestChange "Our Privacy Policy changed."  (one change, in place of auth's list)
///
/// No app transaction is read (a simulator build has none to give): its install
/// date is the one given, and there is nothing to send as an install.
@MainActor
final class ScenarioAgeRange: AgeRangeStore {
    private let scenario: String
    private let rule: StoreAgeRules.ChangeRule
    private let installedAt: Date
    private let parentAnswer: Bool?
    private var answers: AsyncStream<ParentAnswer>.Continuation?

    /// The scenario store when the launch asks for one.
    static func fromLaunchArguments(_ defaults: UserDefaults = .standard) -> ScenarioAgeRange? {
        guard let scenario = defaults.string(forKey: "StoreAgeFake") else { return nil }
        let rule: StoreAgeRules.ChangeRule
        switch defaults.string(forKey: "StoreAgeChangeRule") {
        case "consent": rule = .parentalConsent
        case "notify": rule = .adultNotification
        default: rule = .notRequired
        }
        let installed = defaults.string(forKey: "StoreAgeInstalledAt").flatMap(SignificantChange.date) ?? .distantPast
        let answer = defaults.string(forKey: "StoreAgeParentAnswer").map { $0 == "approve" }
        return ScenarioAgeRange(scenario: scenario, rule: rule, installedAt: installed, parentAnswer: answer)
    }

    init(scenario: String, rule: StoreAgeRules.ChangeRule, installedAt: Date, parentAnswer: Bool?) {
        self.scenario = scenario
        self.rule = rule
        self.installedAt = installedAt
        self.parentAnswer = parentAnswer
    }

    var supported: Bool { true }

    func isEligible() async -> Bool? { scenario != "ineligible" }

    func requestAgeRange() async -> StoreAgeRules.Answer? {
        if let group = AgeGroup(rawValue: scenario) { return .group(group) }
        return scenario == "declined" ? .declined : .failed
    }

    func changeRule() async -> StoreAgeRules.ChangeRule? { rule }

    func appTransaction() async -> AppTransactionFacts? {
        AppTransactionFacts(jws: "", originalPurchaseDate: installedAt)
    }

    func askParent(_ description: String) async -> Bool {
        if let parentAnswer {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(6))
                self?.answers?.yield(ParentAnswer(description: description, approved: parentAnswer))
            }
        }
        return true
    }

    func showAcknowledgment(_ description: String) async -> Bool { true }

    func parentAnswers() -> AsyncStream<ParentAnswer> {
        AsyncStream { continuation in self.answers = continuation }
    }
}
#endif
