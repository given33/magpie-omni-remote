import SwiftData
import SwiftUI

// MARK: - 多服务器管理
struct ServerSwitcherSheet: View {
    @Query(sort: \Connection.sortOrder) private var connections: [Connection]
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var showingAdd = false
    @State private var editing: Connection?
    @State private var switchingID: UUID?
    @State private var presentedActiveID: UUID?
    @State private var errorMessage: String?

    private var activeConnection: Connection? {
        connections.first { $0.id == presentedActiveID }
    }

    private var others: [Connection] {
        connections.filter { $0.id != presentedActiveID }
    }

    var body: some View {
        NavigationStack {
            List {
                if let active = activeConnection {
                    Section {
                        serverRow(active, active: true)
                    } header: {
                        Text(String(localized: "当前服务器"))
                    }
                }

                if !others.isEmpty {
                    Section {
                        ForEach(others) { connection in
                            Button {
                                switchTo(connection)
                            } label: {
                                serverRow(connection, active: false)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    delete(connection)
                                } label: {
                                    Label(String(localized: "删除"), systemImage: "trash")
                                }
                                Button {
                                    editing = connection
                                } label: {
                                    Label(String(localized: "编辑"), systemImage: "pencil")
                                }
                                .tint(MagpieTheme.accent)
                            }
                        }
                    } header: {
                        Text(String(localized: "其他服务器"))
                    }
                }

                Section {
                    Button {
                        MagpieHaptics.selection()
                        showingAdd = true
                    } label: {
                        Label(String(localized: "添加服务器"), systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MagpieTheme.accent)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .disabled(switchingID != nil)
            .navigationTitle(String(localized: "多服务器管理"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                        .disabled(switchingID != nil)
                }
            }
            .sheet(isPresented: $showingAdd) {
                ConnectionEditView()
            }
            .sheet(item: $editing) { connection in
                ConnectionEditView(editing: connection)
            }
            .overlay {
                if switchingID != nil {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(MagpieTone.ink)
                        Text(String(localized: "正在切换服务器…"))
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(MagpieTone.ink)
                    }
                    .padding(16)
                    .magpieToneFloatingDialog(cornerRadius: 20)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isModal)
                }
            }
        }
        .interactiveDismissDisabled(switchingID != nil)
        .onChange(of: app.activeID, initial: true) { _, id in
            if switchingID == nil { presentedActiveID = id }
        }
    }

    private func serverRow(_ connection: Connection, active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return HStack(spacing: 12) {
            Image(systemName: "server.rack")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? MagpieTone.success : MagpieTone.inkSecondary)
                .frame(width: 40, height: 40)
                .background(active ? MagpieTone.success.opacity(0.09) : MagpieTone.subtle, in: shape)
                .overlay(shape.strokeBorder(active ? MagpieTone.success.opacity(0.28) : MagpieTone.border, lineWidth: 0.75))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(connection.name)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(MagpieTone.ink)
                    if active {
                        MagpieStatusChip(text: String(localized: "已连接"), color: MagpieTone.success)
                    } else if switchingID == connection.id {
                        MagpieStatusChip(text: String(localized: "正在连接"), color: MagpieTone.inkMuted)
                    }
                }
                Text(connection.urlString)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(MagpieTone.inkMuted)
                    .lineLimit(1)
            }

            Spacer()

            if active {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(MagpieTone.success)
            } else if switchingID == connection.id {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(connection.name)
        .accessibilityValue(connection.urlString)
        .accessibilityHint(active ? String(localized: "当前已连接的服务器") : String(localized: "点按切换到此服务器"))
    }

    private func switchTo(_ connection: Connection) {
        guard switchingID == nil else { return }
        MagpieHaptics.selection()
        switchingID = connection.id
        errorMessage = nil
        // Copy SwiftData fields before crossing the async boundary.
        let id = connection.id
        let name = connection.name
        let urlString = connection.urlString
        let fingerprint = connection.pinnedFingerprint
        Task {
            let switched = await app.activate(
                id: id, name: name, urlString: urlString, fingerprint: fingerprint
            )
            if switched {
                dismiss()
            } else {
                switchingID = nil
                presentedActiveID = app.activeID
                errorMessage = app.errorMessage ?? String(localized: "无法连接到这个服务器。")
            }
        }
    }

    private func delete(_ connection: Connection) {
        let wasActive = connection.id == app.activeID
        if let family = connection.familyID {
            for peer in connections where peer.familyID == family && peer.id != connection.id {
                peer.familyID = nil
                peer.fleetRole = nil
            }
        }
        ClientCertificateStore.delete(for: connection.id.uuidString)
        KeychainStore.delete(for: connection.id.uuidString)
        context.delete(connection)
        try? context.save()
        if wasActive {
            app.disconnect()
            dismiss()
        }
    }
}
