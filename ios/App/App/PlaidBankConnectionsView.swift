import Combine
import FirebaseFirestore
import LinkKit
import SwiftUI
import SpendWiseNativeCore

@available(iOS 17.0, *)
struct PlaidBankConnectionsView: View {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @StateObject private var model: PlaidBankConnectionsViewModel
    @State private var disconnectTarget: PlaidBankConnection?

    init(userId: String, onTransactionsChanged: @escaping () -> Void) {
        _model = StateObject(wrappedValue: PlaidBankConnectionsViewModel(
            userId: userId,
            onTransactionsChanged: onTransactionsChanged
        ))
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    connectionHero

                    if let message = model.feedbackMessage {
                        feedbackBanner(message, isError: model.feedbackIsError)
                    }

                    if model.connections.isEmpty {
                        if model.isLoading {
                            loadingState
                        } else {
                            emptyState
                        }
                    } else {
                        connectionsSection
                    }

                    privacyNote
                    Spacer(minLength: 48)
                }
                .padding(.horizontal, SpendWiseLayout.screenMargin)
                .padding(.top, SpendWiseSpacing.sm)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Connected Banks")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
        .tint(SpendWiseColors.accentBlue)
        .sheet(isPresented: $model.isPresentingLink) {
            if let session = model.linkSession {
                session.sheet()
                    .ignoresSafeArea()
            }
        }
        .confirmationDialog(
            "Disconnect \(disconnectTarget?.institutionName ?? "bank")?",
            isPresented: Binding(
                get: { disconnectTarget != nil },
                set: { if !$0 { disconnectTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Disconnect Bank", role: .destructive) {
                guard let connection = disconnectTarget else { return }
                disconnectTarget = nil
                Task { await model.disconnect(connection) }
            }
            Button("Cancel", role: .cancel) { disconnectTarget = nil }
        } message: {
            Text("Automatic imports will stop. Expenses already added to SpendWise will remain in your account.")
        }
        .onAppear { model.startListening() }
        .onDisappear { model.stopListening() }
    }

    private var connectionHero: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(SpendWiseColors.blueSelectedSurface)
                            .frame(width: 52, height: 52)
                        Image(systemName: "building.columns.fill")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Your spending, kept current")
                            .font(SpendWiseFont.scaled(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("Link an account once. Posted transactions arrive with their merchant, category, date, and original currency.")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button {
                    HapticFeedback.medium()
                    Task { await model.connectBank() }
                } label: {
                    HStack(spacing: SpendWiseSpacing.sm) {
                        if model.isConnecting {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .bold))
                        }
                        Text(model.connections.isEmpty ? "Connect a bank" : "Connect another bank")
                            .font(SpendWiseFont.body.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(SpendWiseColors.buttonBlue, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.isConnecting)
                .opacity(model.isConnecting ? 0.72 : 1)
            }
        }
    }

    private var connectionsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("YOUR CONNECTIONS")
                .font(SpendWiseFont.label)
                .tracking(0.8)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .padding(.horizontal, SpendWiseSpacing.xs)

            ForEach(model.connections) { connection in
                connectionCard(connection)
            }
        }
    }

    private func connectionCard(_ connection: PlaidBankConnection) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: SpendWiseSpacing.md) {
                    institutionMark(connection)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(connection.institutionName)
                            .font(SpendWiseFont.body.weight(.semibold))
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)
                        Text(connection.statusLine)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(connection.needsAttention
                                ? SpendWiseColors.accentOrange
                                : SpendWiseColors.textTertiary)
                    }

                    Spacer(minLength: 8)
                    statusPill(connection)
                }
                .padding(.bottom, SpendWiseSpacing.md)

                Divider().overlay(SpendWiseColors.separator)

                VStack(spacing: 0) {
                    ForEach(Array(connection.accounts.enumerated()), id: \.element.id) { index, account in
                        accountRow(account)
                        if index < connection.accounts.count - 1 {
                            Divider()
                                .overlay(SpendWiseColors.separator)
                                .padding(.leading, 38)
                        }
                    }
                }

                Divider().overlay(SpendWiseColors.separator)

                HStack(spacing: SpendWiseSpacing.sm) {
                    Button {
                        HapticFeedback.light()
                        if connection.needsAttention {
                            Task { await model.connectBank(connection) }
                        } else {
                            Task { await model.sync(connection) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if model.syncingConnectionIDs.contains(connection.id)
                                || model.repairingConnectionID == connection.id {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: connection.needsAttention
                                    ? "link.badge.plus"
                                    : "arrow.clockwise")
                            }
                            Text(connection.needsAttention ? "Reconnect" : "Refresh")
                        }
                        .font(SpendWiseFont.callout.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .disabled(
                        model.syncingConnectionIDs.contains(connection.id)
                            || model.isConnecting
                    )

                    Divider()
                        .overlay(SpendWiseColors.separator)
                        .frame(height: 24)

                    Button {
                        HapticFeedback.light()
                        disconnectTarget = connection
                    } label: {
                        Text("Disconnect")
                            .font(SpendWiseFont.callout.weight(.semibold))
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func institutionMark(_ connection: PlaidBankConnection) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(connection.brandColor.opacity(0.13))
                .frame(width: 46, height: 46)
            if let image = connection.logoImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
                    .frame(width: 46, height: 46)
            } else {
                Image(systemName: "building.columns")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(connection.brandColor)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(SpendWiseColors.iconHairline, lineWidth: 0.5)
        }
    }

    private func statusPill(_ connection: PlaidBankConnection) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connection.needsAttention
                    ? SpendWiseColors.accentOrange
                    : SpendWiseColors.accentGreen)
                .frame(width: 6, height: 6)
            Text(connection.needsAttention ? "Action needed" : "Connected")
                .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
        }
        .foregroundStyle(connection.needsAttention
            ? SpendWiseColors.accentOrange
            : SpendWiseColors.accentGreen)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            (connection.needsAttention
                ? SpendWiseColors.accentOrange
                : SpendWiseColors.accentGreen).opacity(0.10),
            in: Capsule()
        )
    }

    private func accountRow(_ account: PlaidBankAccount) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: account.symbolName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(SpendWiseColors.textSecondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .font(SpendWiseFont.callout.weight(.medium))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text(account.detailLine)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            Spacer(minLength: 8)
            if let currency = account.currency {
                Text(currency)
                    .font(SpendWiseFont.scaled(size: 11, weight: .bold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .padding(.vertical, SpendWiseLayout.rowVerticalPadding)
    }

    private var emptyState: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            Text("No banks connected")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text("Your manually added expenses stay exactly as they are. Connect only when you want automatic imports.")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xl)
    }

    private var loadingState: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            ProgressView()
            Text("Loading your connections...")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xl)
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: SpendWiseSpacing.sm) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(SpendWiseColors.accentGreen)
            Text("Securely powered by Plaid. SpendWise never receives your bank password. You can revoke access here at any time.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, SpendWiseSpacing.xs)
    }

    private func feedbackBanner(_ message: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: SpendWiseSpacing.sm) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
            Text(message)
                .font(SpendWiseFont.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isError ? SpendWiseColors.accentRed : SpendWiseColors.accentGreen)
        .padding(SpendWiseSpacing.md)
        .background(
            (isError ? SpendWiseColors.accentRed : SpendWiseColors.accentGreen).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

@available(iOS 17.0, *)
@MainActor
private final class PlaidBankConnectionsViewModel: ObservableObject {
    @Published var connections: [PlaidBankConnection] = []
    @Published var isLoading = true
    @Published var isConnecting = false
    @Published var syncingConnectionIDs: Set<String> = []
    @Published var feedbackMessage: String?
    @Published var feedbackIsError = false
    @Published var linkSession: PlaidLinkSession?
    @Published var isPresentingLink = false
    @Published var repairingConnectionID: String?

    private let userId: String
    private let onTransactionsChanged: () -> Void
    private var listener: ListenerRegistration?

    init(userId: String, onTransactionsChanged: @escaping () -> Void) {
        self.userId = userId
        self.onTransactionsChanged = onTransactionsChanged
    }

    func startListening() {
        guard listener == nil else { return }
        isLoading = true
        listener = Firestore.firestore()
            .collection("users")
            .document(userId)
            .collection("bankConnections")
            .addSnapshotListener { [weak self] snapshot, error in
                Task { @MainActor in
                    guard let self else { return }
                    self.isLoading = false
                    if let error {
                        self.show(error.localizedDescription, isError: true)
                        return
                    }
                    self.connections = (snapshot?.documents ?? [])
                        .compactMap(PlaidBankConnection.init)
                        .filter { $0.status != "disconnected" }
                        .sorted { $0.createdAt > $1.createdAt }
                }
            }
    }

    func stopListening() {
        listener?.remove()
        listener = nil
    }

    func connectBank(_ existingConnection: PlaidBankConnection? = nil) async {
        guard !isConnecting else { return }
        isConnecting = true
        repairingConnectionID = existingConnection?.id
        feedbackMessage = nil
        do {
            let token: String
            if let existingConnection {
                token = try await FirebaseFunctionsClient.createPlaidUpdateLinkToken(
                    requesterUid: userId,
                    connectionId: existingConnection.id
                )
            } else {
                token = try await FirebaseFunctionsClient.createPlaidLinkToken(requesterUid: userId)
            }
            let configuration = LinkTokenConfiguration(
                token: token,
                onSuccess: { [weak self] success in
                    Task { @MainActor in
                        guard let self else { return }
                        self.isPresentingLink = false
                        if let existingConnection {
                            await self.finishRepair(existingConnection)
                        } else {
                            await self.finishConnection(
                                publicToken: success.publicToken,
                                linkSessionId: success.metadata.linkSessionID
                            )
                        }
                    }
                },
                onExit: { [weak self] exit in
                    Task { @MainActor in
                        guard let self else { return }
                        self.isPresentingLink = false
                        self.isConnecting = false
                        self.repairingConnectionID = nil
                        if let error = exit.error {
                            self.show(
                                error.displayMessage ?? "The bank connection was not completed. Please try again.",
                                isError: true
                            )
                        }
                    }
                },
                onEvent: nil,
                onLoad: nil
            )
            linkSession = try Plaid.createPlaidLinkSession(configuration: configuration)
            isPresentingLink = true
        } catch {
            isConnecting = false
            repairingConnectionID = nil
            show(error.localizedDescription, isError: true)
        }
    }

    func sync(_ connection: PlaidBankConnection) async {
        guard !syncingConnectionIDs.contains(connection.id) else { return }
        syncingConnectionIDs.insert(connection.id)
        defer { syncingConnectionIDs.remove(connection.id) }
        do {
            let result = try await FirebaseFunctionsClient.syncPlaid(
                requesterUid: userId,
                connectionId: connection.id
            )
            let imported = result["importedCount"] as? Int ?? 0
            let updated = result["updatedCount"] as? Int ?? 0
            let removed = result["removedCount"] as? Int ?? 0
            show(syncMessage(imported: imported, updated: updated, removed: removed), isError: false)
            onTransactionsChanged()
        } catch {
            show(error.localizedDescription, isError: true)
        }
    }

    func disconnect(_ connection: PlaidBankConnection) async {
        syncingConnectionIDs.insert(connection.id)
        defer { syncingConnectionIDs.remove(connection.id) }
        do {
            try await FirebaseFunctionsClient.disconnectPlaid(
                requesterUid: userId,
                connectionId: connection.id
            )
            show("\(connection.institutionName) disconnected. Existing entries were kept.", isError: false)
        } catch {
            show(error.localizedDescription, isError: true)
        }
    }

    private func finishConnection(publicToken: String, linkSessionId: String) async {
        do {
            let result = try await FirebaseFunctionsClient.exchangePlaidPublicToken(
                requesterUid: userId,
                publicToken: publicToken,
                linkSessionId: linkSessionId
            )
            let institution = result["institutionName"] as? String ?? "Bank"
            let sync = result["sync"] as? [String: Any]
            let imported = sync?["importedCount"] as? Int ?? 0
            show(imported > 0
                ? "\(institution) connected. \(imported) transactions added."
                : "\(institution) connected. Transactions will appear as the bank makes them available.",
                 isError: false)
            onTransactionsChanged()
        } catch {
            show(error.localizedDescription, isError: true)
        }
        isConnecting = false
        repairingConnectionID = nil
        linkSession = nil
    }

    private func finishRepair(_ connection: PlaidBankConnection) async {
        do {
            let result = try await FirebaseFunctionsClient.syncPlaid(
                requesterUid: userId,
                connectionId: connection.id
            )
            let imported = result["importedCount"] as? Int ?? 0
            let updated = result["updatedCount"] as? Int ?? 0
            let removed = result["removedCount"] as? Int ?? 0
            let detail = syncMessage(imported: imported, updated: updated, removed: removed)
            show("\(connection.institutionName) reconnected. \(detail)", isError: false)
            onTransactionsChanged()
        } catch {
            show(error.localizedDescription, isError: true)
        }
        isConnecting = false
        repairingConnectionID = nil
        linkSession = nil
    }

    private func show(_ message: String, isError: Bool) {
        feedbackMessage = message
        feedbackIsError = isError
    }

    private func syncMessage(imported: Int, updated: Int, removed: Int) -> String {
        let changes = imported + updated + removed
        if changes == 0 { return "Everything is already up to date." }
        var parts: [String] = []
        if imported > 0 { parts.append("\(imported) added") }
        if updated > 0 { parts.append("\(updated) updated") }
        if removed > 0 { parts.append("\(removed) removed") }
        return "Bank activity refreshed: \(parts.joined(separator: ", "))."
    }
}

private struct PlaidBankConnection: Identifiable {
    let id: String
    let institutionName: String
    let institutionLogo: String?
    let institutionPrimaryColor: String?
    let accounts: [PlaidBankAccount]
    let status: String
    let syncState: String
    let attentionReason: String?
    let actionDueAt: Date?
    let lastSyncedAt: Date?
    let createdAt: Date

    init?(_ document: QueryDocumentSnapshot) {
        let data = document.data()
        guard data["provider"] as? String == "plaid" else { return nil }
        id = document.documentID
        institutionName = data["institutionName"] as? String ?? "Linked institution"
        institutionLogo = data["institutionLogo"] as? String
        institutionPrimaryColor = data["institutionPrimaryColor"] as? String
        status = data["status"] as? String ?? "active"
        syncState = data["syncState"] as? String ?? "waiting"
        attentionReason = data["attentionReason"] as? String
        actionDueAt = (data["actionDueAt"] as? Timestamp)?.dateValue()
        lastSyncedAt = (data["lastSyncedAt"] as? Timestamp)?.dateValue()
        createdAt = (data["createdAt"] as? Timestamp)?.dateValue() ?? .distantPast
        accounts = (data["accounts"] as? [[String: Any]] ?? []).compactMap(PlaidBankAccount.init)
    }

    var needsAttention: Bool { status == "requires_action" || syncState == "error" }

    var statusLine: String {
        if needsAttention {
            switch attentionReason {
            case "PENDING_DISCONNECT", "PENDING_EXPIRATION":
                if let actionDueAt {
                    return "Reconnect by \(actionDueAt.formatted(date: .abbreviated, time: .omitted))"
                }
                return "Reconnect soon to keep automatic imports active"
            case "USER_PERMISSION_REVOKED":
                return "Bank access was revoked. Reconnect to continue"
            case "USER_ACCOUNT_REVOKED":
                return "One account needs permission again"
            default:
                return "Open the connection again to restore updates"
            }
        }
        if let lastSyncedAt {
            return "Updated \(lastSyncedAt.formatted(.relative(presentation: .named)))"
        }
        return "Waiting for the first bank update"
    }

    var logoImage: UIImage? {
        guard let institutionLogo,
              let data = Data(base64Encoded: institutionLogo) else { return nil }
        return UIImage(data: data)
    }

    var brandColor: Color {
        guard let value = institutionPrimaryColor else { return SpendWiseColors.accentBlue }
        return Color(hexString: value) ?? SpendWiseColors.accentBlue
    }
}

private struct PlaidBankAccount: Identifiable {
    let id: String
    let name: String
    let mask: String?
    let type: String
    let subtype: String?
    let currency: String?

    init?(_ data: [String: Any]) {
        guard let id = data["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        name = data["name"] as? String ?? "Account"
        mask = data["mask"] as? String
        type = data["type"] as? String ?? "depository"
        subtype = data["subtype"] as? String
        currency = data["currency"] as? String
    }

    var symbolName: String {
        switch type {
        case "credit": return "creditcard"
        case "loan": return "banknote"
        case "investment": return "chart.line.uptrend.xyaxis"
        default: return "building.columns"
        }
    }

    var detailLine: String {
        let kind = (subtype ?? type).replacingOccurrences(of: "_", with: " ").capitalized
        guard let mask, !mask.isEmpty else { return kind }
        return "\(kind)  •••• \(mask)"
    }
}

private extension Color {
    init?(hexString: String) {
        let value = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard value.count == 6, let number = UInt64(value, radix: 16) else { return nil }
        self.init(
            red: Double((number >> 16) & 0xFF) / 255,
            green: Double((number >> 8) & 0xFF) / 255,
            blue: Double(number & 0xFF) / 255
        )
    }
}
