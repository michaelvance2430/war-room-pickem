import SwiftUI
import Combine

enum AppLinks {
    static let privacy = URL(string: "https://app.war-room-picks.com/privacy")!
    static let terms = URL(string: "https://app.war-room-picks.com/terms")!
    static let support = URL(string: "https://app.war-room-picks.com/support")!
    static let patreon = URL(string: "https://www.patreon.com/c/WarRoomPickem?utm_campaign=creatorshare_creator")!
    static let supportEmail = "support@war-room-picks.com"

    static func issueReport(sportId: String, leagueName: String) -> URL {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: "War Room Field Report — \(sportId.uppercased())"),
            URLQueryItem(
                name: "body",
                value: """
                WHAT HAPPENED OR WHAT SHOULD WE BUILD?


                WHAT DID YOU EXPECT?


                HOW CAN WE RECREATE IT? (OPTIONAL)


                — APP DETAILS —
                League: \(leagueName)
                Sport: \(sportId.uppercased())
                Version: \(version) (Build \(build))
                System: \(system)
                """
            )
        ]
        return components.url ?? URL(string: "mailto:\(supportEmail)")!
    }
}

enum LockerContentSafety {
    static let blockedPhrases = [
        "go die", "kill yourself", "kys", "nigger", "faggot", "retard"
    ]

    static func violation(in body: String) -> String? {
        let normalized = body
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return blockedPhrases.first { normalized.contains($0) }
    }
}

@MainActor
final class LockerSafetyStore: ObservableObject {
    @Published private(set) var blockedUserIDs: Set<UUID>
    private let key = "warroom-blocked-locker-users"

    init() {
        blockedUserIDs = Set(
            UserDefaults.standard.stringArray(forKey: key)?.compactMap(UUID.init(uuidString:)) ?? []
        )
    }

    func block(_ userID: UUID) {
        blockedUserIDs.insert(userID)
        persist()
    }

    func unblock(_ userID: UUID) {
        blockedUserIDs.remove(userID)
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(blockedUserIDs.map(\.uuidString).sorted(), forKey: key)
    }
}

struct AccountSettingsAccess: ViewModifier {
    @State private var showingAccountSettings = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Spacer()
                    Button { showingAccountSettings = true } label: {
                        Label("Account", systemImage: "person.crop.circle")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                    .accessibilityIdentifier("account-settings-open")
                }
                .foregroundStyle(.white).background(.black)
            }
            .sheet(isPresented: $showingAccountSettings) {
                NavigationStack {
                    SafetyAndSupportView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showingAccountSettings = false }
                            }
                        }
                }
            }
    }
}

extension View {
    func accountSettingsAccess() -> some View { modifier(AccountSettingsAccess()) }
}

struct SafetyAndSupportView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var showingDeleteConfirmation = false
    @State private var deleting = false
    @State private var deletionError: String?

    var body: some View {
        List {
            Section("Account") {
                Text("Deleting your account permanently removes your login and personal profile information. Completed league results remain as anonymized historical records so past standings do not change. If you own a league, ownership passes to another active member, prioritizing a co-commissioner. Leagues with no other active members are archived.")
                if let deletionError {
                    Text(deletionError).foregroundStyle(.red)
                }
                Button("Delete Account", role: .destructive) {
                    showingDeleteConfirmation = true
                }
                .accessibilityIdentifier("delete-account-open")
                .disabled(deleting)
                if deleting { ProgressView("Deleting your account…") }
            }

            Section("Policies") {
                Link("Privacy Policy", destination: AppLinks.privacy)
                Link("Terms of Use", destination: AppLinks.terms)
                Link("Support", destination: AppLinks.support)
            }

            Section("Locker Room Safety") {
                Text("War Room has zero tolerance for objectionable content or abusive users. Use the visible safety menu on another player’s message—or press and hold it—to report the content or block that player. Blocked players are hidden from your Locker Room.")
                Link("Contact \(AppLinks.supportEmail)", destination: URL(string: "mailto:\(AppLinks.supportEmail)")!)
            }

        }
        .navigationTitle("Account Settings")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(deleting)
        .alert(
            "Permanently delete your account?",
            isPresented: $showingDeleteConfirmation
        ) {
            Button("Delete Account Permanently", role: .destructive) {
                Task { await deleteAccount() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This cannot be undone. Your login and personal profile will be removed.")
        }
    }

    private func deleteAccount() async {
        deleting = true
        deletionError = nil
        do {
            try await auth.deleteAccount()
        } catch {
            deletionError = error.localizedDescription
        }
        deleting = false
    }
}
