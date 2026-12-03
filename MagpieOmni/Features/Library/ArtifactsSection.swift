import Foundation
import Observation
import SwiftUI
import UIKit

@Observable
@MainActor
final class ArtifactsViewModel {
    var artifacts: [ArtifactDTO] = []
    var agents: [String] = []
    var isLoading = false
    var isWorking = false
    var errorMessage: String?

    func load(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let res: ArtifactsResponseDTO = try await client.send(
                .get("/api/artifacts"),
                as: ArtifactsResponseDTO.self,
                timeout: 60
            )
            self.artifacts = res.artifacts
            self.agents = res.agents ?? []
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func share(client: MagpieAPIClient, id: String) async -> String? {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            struct Body: Encodable { let ID: String }
            let res: ArtifactShareResultDTO = try await client.send(
                .post("/api/artifacts/share", body: Body(ID: id)),
                as: ArtifactShareResultDTO.self,
                timeout: 30
            )
            await load(client: client)
            MagpieHaptics.success()
            return res.url
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func unshare(client: MagpieAPIClient, id: String) async -> Bool {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            struct Body: Encodable { let ID: String }
            _ = try await client.sendData(try Endpoint.post("/api/artifacts/unshare", body: Body(ID: id)))
            await load(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func delete(client: MagpieAPIClient, id: String) async -> Bool {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            struct Body: Encodable { let ID: String }
            _ = try await client.sendData(try Endpoint.post("/api/artifacts/delete", body: Body(ID: id)))
            artifacts.removeAll { $0.id == id }
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }
}

/// Library › 产物（Magpie Artifacts）：浏览、分享或删除 Agent 发布的可视化网页产物。
struct ArtifactsSection: View {
    var searchText: String = ""
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var viewModel = ArtifactsViewModel()
    @State private var selectedArtifact: ArtifactDTO?
    @State private var pendingDelete: ArtifactDTO?
    @State private var copiedLinkNotice: String?

    private var filteredArtifacts: [ArtifactDTO] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return viewModel.artifacts }
        return viewModel.artifacts.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MagpieSectionLabel(
                    title: String(localized: "产物"),
                    detail: "\(filteredArtifacts.count)"
                )
                Spacer()
                if viewModel.isLoading || viewModel.isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        guard let client = app.client else { return }
                        Task { await viewModel.load(client: client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let error = viewModel.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(error)
                }
                .font(.caption)
                .foregroundStyle(MagpieTheme.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .magpieCard(padding: 12)
            }

            if let copiedLinkNotice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(copiedLinkNotice)
                }
                .font(.caption)
                .foregroundStyle(MagpieTheme.green)
                .frame(maxWidth: .infinity, alignment: .leading)
                .magpieCard(padding: 12)
            }

            if viewModel.isLoading && viewModel.artifacts.isEmpty {
                ProgressView(String(localized: "加载产物列表…"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else if filteredArtifacts.isEmpty {
                emptyState
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredArtifacts) { item in
                        Button {
                            selectedArtifact = item
                        } label: {
                            artifactCard(item)
                        }
                        .buttonStyle(MagpiePressableStyle())
                    }
                }
            }
        }
        .task {
            if let client = app.client, viewModel.artifacts.isEmpty {
                await viewModel.load(client: client)
            }
        }
        .sheet(item: $selectedArtifact) { artifact in
            ArtifactDetailSheet(
                artifact: artifact,
                openRemoteURL: { raw in
                    openRemote(raw)
                },
                onShare: {
                    guard let client = app.client else { return nil }
                    return await viewModel.share(client: client, id: artifact.id)
                },
                onUnshare: {
                    guard let client = app.client else { return false }
                    return await viewModel.unshare(client: client, id: artifact.id)
                },
                onDelete: {
                    guard let client = app.client else { return false }
                    return await viewModel.delete(client: client, id: artifact.id)
                }
            )
        }
        .alert(
            String(localized: "删除作品「\(pendingDelete?.title ?? "")」？"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button(String(localized: "删除"), role: .destructive) {
                if let item = pendingDelete, let client = app.client {
                    Task { _ = await viewModel.delete(client: client, id: item.id) }
                }
                pendingDelete = nil
            }
            Button(String(localized: "取消"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(String(localized: "会同时删除该作品的所有历史版本。"))
        }
    }

    private func artifactCard(_ item: ArtifactDTO) -> some View {
        let latest = item.versions.first
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(MagpieTheme.accentSoft)
                        .frame(width: 38, height: 38)
                    Image(systemName: "doc.richtext.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MagpieTheme.accent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.title.isEmpty ? item.id : item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(1)
                        if let shared = item.shared, !shared.isEmpty {
                            MagpieStatusChip(text: String(localized: "已分享"), color: MagpieTheme.green)
                        }
                    }

                    if let desc = item.description, !desc.isEmpty {
                        Text(desc)
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            HStack(spacing: 8) {
                Text(String(localized: "\(item.versions.count) 个版本"))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MagpieTheme.textSecondary)
                if let agent = latest?.displayAgent {
                    Text("· \(agent)")
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                Spacer()
                if let size = latest?.size, size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
            }
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
        .contextMenu {
            Button {
                openRemote(item.url)
            } label: {
                Label(String(localized: "在浏览器打开"), systemImage: "safari")
            }
            if let shared = item.shared, !shared.isEmpty {
                Button {
                    UIPasteboard.general.string = shared
                    copiedLinkNotice = String(localized: "已复制分享链接")
                    MagpieHaptics.success()
                } label: {
                    Label(String(localized: "复制分享链接"), systemImage: "link")
                }
            }
            Button(role: .destructive) {
                pendingDelete = item
            } label: {
                Label(String(localized: "删除作品"), systemImage: "trash")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 32))
                .foregroundStyle(MagpieTheme.textMuted.opacity(0.65))
            Text(String(localized: "暂无产物"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagpieTheme.textPrimary)
            if !viewModel.agents.isEmpty {
                Text(String(localized: "支持发布产物的 Agent：\(viewModel.agents.joined(separator: "、"))"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                Text(String(localized: "Agent 通过 Magpie Artifacts MCP 发布网页、图表或报告后会显示在这里。"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .magpieCard()
    }

    private func openRemote(_ raw: String) {
        if let base = app.activeURL,
           let url = ArtifactDTO.remoteURL(from: raw, serverBaseURL: base) {
            openURL(url)
        } else if let url = URL(string: raw) {
            openURL(url)
        }
    }
}

private struct ArtifactDetailSheet: View {
    let artifact: ArtifactDTO
    let openRemoteURL: (String) -> Void
    let onShare: () async -> String?
    let onUnshare: () async -> Bool
    let onDelete: () async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var shareURL: String?
    @State private var working = false
    @State private var showingDeleteConfirm = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(artifact.title.isEmpty ? artifact.id : artifact.title)
                            .font(.headline)
                            .foregroundStyle(MagpieTheme.textPrimary)
                        if let desc = artifact.description, !desc.isEmpty {
                            Text(desc)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }
                        HStack(spacing: 10) {
                            Button {
                                openRemoteURL(artifact.url)
                            } label: {
                                Label(String(localized: "打开最新预览"), systemImage: "safari.fill")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(MagpiePrimaryButtonStyle(tint: MagpieTheme.accent))

                            if let link = shareURL ?? artifact.shared, !link.isEmpty {
                                Button {
                                    UIPasteboard.general.string = link
                                    MagpieHaptics.success()
                                } label: {
                                    Label(String(localized: "复制分享链接"), systemImage: "link")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)

                                Button(role: .destructive) {
                                    working = true
                                    Task {
                                        if await onUnshare() {
                                            shareURL = ""
                                        }
                                        working = false
                                    }
                                } label: {
                                    Text(String(localized: "取消分享"))
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                            } else {
                                Button {
                                    working = true
                                    Task {
                                        if let url = await onShare() {
                                            shareURL = url
                                            UIPasteboard.general.string = url
                                        }
                                        working = false
                                    }
                                } label: {
                                    Label(String(localized: "公开分享"), systemImage: "square.and.arrow.up")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .disabled(working)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .magpieCard()

                    if !artifact.versions.isEmpty {
                        MagpieSectionLabel(
                            title: String(localized: "版本历史"),
                            detail: "\(artifact.versions.count)"
                        )
                        VStack(spacing: 0) {
                            ForEach(Array(artifact.versions.enumerated()), id: \.element.id) { index, ver in
                                Button {
                                    openRemoteURL(ver.url)
                                } label: {
                                    HStack(spacing: 10) {
                                        Text("v\(ver.n)")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.accent)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(MagpieTheme.accentSoft, in: Capsule())

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(ver.label?.isEmpty == false ? ver.label! : String(localized: "版本 \(ver.n)"))
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                            HStack(spacing: 6) {
                                                if let agent = ver.displayAgent {
                                                    Text(agent)
                                                }
                                                if let files = ver.files {
                                                    Text(String(localized: "\(files) 个文件"))
                                                }
                                                if let size = ver.size, size > 0 {
                                                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                                }
                                            }
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                        }

                                        Spacer()

                                        Image(systemName: "arrow.up.right.square")
                                            .font(.caption)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if index < artifact.versions.count - 1 {
                                    Divider().background(MagpieTheme.borderSubtle).padding(.leading, 48)
                                }
                            }
                        }
                        .magpieCard(padding: 0)
                    }

                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label(String(localized: "删除作品"), systemImage: "trash")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MagpieTheme.red)
                    .background(MagpieTheme.redSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "作品详情"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .alert(String(localized: "删除这个作品？"), isPresented: $showingDeleteConfirm) {
                Button(String(localized: "删除"), role: .destructive) {
                    working = true
                    Task {
                        let ok = await onDelete()
                        working = false
                        if ok { dismiss() }
                    }
                }
                Button(String(localized: "取消"), role: .cancel) {}
            }
        }
    }
}
