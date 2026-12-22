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

import SwiftUI

/// In place of the notes while the account is held because the App
/// Store says the person is younger than it: move the account
/// down, behind the password check of account deletion, or sign
/// out. Asked again every minute while it is up; when the store
/// can't answer, the hold stays with only "Sign out". Never a link
/// to Apple's settings, and no words about how the store knows.
struct StoreAgeScreen: View {
    let held: StoreAgeCheck.Held
    @EnvironmentObject private var authManager: AuthManager
    @State private var confirming = false
    @State private var confirmingSignOut = false

    /// How often the screen asks the store again while it is up.
    static let recheckInterval: Duration = .seconds(60)

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.brandAccent)
                    .accessibilityHidden(true)
                switch held {
                case .checking:
                    ProgressView()
                        .padding(.vertical, 24)
                        .accessibilityIdentifier("store-age-checking")
                case .younger(let group, _):
                    Text(StoreAgeCopy.title(group))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("store-age-title")
                    Text(StoreAgeCopy.text)
                        .font(.body)
                        .foregroundStyle(Color.a11ySecondaryText)
                        .multilineTextAlignment(.center)
                    Button(StoreAgeCopy.change(group)) { confirming = true }
                        .buttonStyle(A11yProminentButtonStyle())
                        .frame(maxWidth: 320)
                        .padding(.top, 8)
                        .accessibilityIdentifier("store-age-change")
                case .cannotCheck:
                    Text(StoreAgeCopy.cannotCheck)
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("store-age-cannot-check")
                }
                Button(StoreAgeCopy.signOut, role: .destructive) { confirmingSignOut = true }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("store-age-sign-out")
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        // Asked again every minute while the screen is up (each open asks too).
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.recheckInterval)
                guard !Task.isCancelled else { break }
                await StoreAgeCheck.shared.recheckHold()
            }
        }
        .sheet(isPresented: $confirming) {
            if case .younger(let group, let minor) = held {
                NavigationStack {
                    StoreAgeConfirmSheet(
                        target: group,
                        text: StoreAgeRules.confirmText(minor: minor, target: group)
                    )
                }
            }
        }
        // The app's usual sign-out: the shell's own confirmation, in its words.
        .confirmationDialog("Logout", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Logout", role: .destructive) {
                Task { await authManager.logout() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Log out? Any unsynced changes will be uploaded first. If you're offline, unsynced notes may be lost.")
        }
    }
}

/// The confirm before a move down: what it does, by what the account is now,
/// and the account's password (the reauth token of
/// `POST /api/v1/auth/reauth/srp/step2`), so someone else holding the phone
/// can't move the owner's account.
struct StoreAgeConfirmSheet: View {
    let target: AgeGroup
    let text: String
    @ObservedObject private var check = StoreAgeCheck.shared
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var submitting = false
    @State private var errorLine: String?

    var body: some View {
        Form {
            Section {
                Text(text)
                    .font(.subheadline)
                    .accessibilityIdentifier("store-age-confirm-text")
            }
            Section("Password") {
                SecureField("Your account password", text: $password)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .disabled(submitting)
                    .accessibilityIdentifier("store-age-password")
            }
            if let errorLine {
                Section {
                    Label(errorLine, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.a11yError)
                        .accessibilityIdentifier("store-age-error")
                }
            }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        if submitting { ProgressView().padding(.trailing, 4) }
                        Text(StoreAgeCopy.confirm)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(password.isEmpty || submitting)
                .accessibilityIdentifier("store-age-confirm")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(StoreAgeCopy.cancel) { dismiss() }
                    .disabled(submitting)
                    .accessibilityIdentifier("store-age-cancel")
            }
        }
        .interactiveDismissDisabled(submitting)
        // Nothing changes under the person typing their password.
        .onAppear { check.confirming = true }
        .onDisappear { check.confirming = false }
    }

    private func submit() async {
        submitting = true
        defer { submitting = false }
        errorLine = nil
        if let line = await check.changeAccount(password: password) {
            errorLine = line
        } else {
            password = ""
            dismiss()
        }
    }
}

/// In place of the app while a significant change waits for a
/// parent's consent (Apple: "Until the parent provides consent, the
/// child must be prevented from accessing the significant update").
/// One line, and "Ask a parent" to send the question again; a decline
/// keeps it. No "Sign out": the consent belongs to the Apple Account.
struct ParentNeededScreen: View {
    @State private var asking = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.brandAccent)
                .accessibilityHidden(true)
            Text(StoreAgeCopy.parentNeeded)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("store-age-parent-needed")
            Button(StoreAgeCopy.askParent) {
                asking = true
                Task {
                    await StoreAgeCheck.shared.askParentAgain()
                    asking = false
                }
            }
            .buttonStyle(A11yProminentButtonStyle())
            .frame(maxWidth: 320)
            .padding(.top, 8)
            .disabled(asking)
            .accessibilityIdentifier("store-age-ask-parent")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
