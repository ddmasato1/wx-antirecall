import SwiftUI

/// One-click lockdown of WeChat's built-in updater (Sparkle). Three independent layers:
/// hosts endpoint block, Sparkle download-cache lock, and the app-bundle immutable lock.
struct UpdateLockView: View {
    @EnvironmentObject var state: AppState
    @State private var isConfirmingUnlock = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            if let banner = state.banner {
                BannerView(banner: banner) {
                    withAnimation(.easeOut(duration: 0.15)) {
                        state.banner = nil
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            statusCard
            actionCard
            explanationCard
        }
        .animation(.easeInOut(duration: 0.18), value: state.banner)
        .task { await state.refreshLockStatus() }
    }

    // MARK: - Derived

    private var overallLocked: Bool { state.lockStatus?.overall == "locked" }
    private var hasStatus: Bool { state.lockStatus != nil }

    private func domainPillTone(for domain: String) -> StatusPill.Tone {
        let blocked = state.lockStatus?.blockedDomains.contains(domain) ?? false
        return blocked ? .good : .warn
    }

    // MARK: - Card 1: Layer status

    private var statusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(overallLocked ? Theme.accent.opacity(0.15) : Theme.amber.opacity(0.15))
                            .frame(width: 34, height: 34)
                        Image(systemName: overallLocked ? "lock.fill" : "lock.open.fill")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(overallLocked ? Theme.accent : Theme.amber)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("微信自动更新封锁")
                            .font(.system(size: 15.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                        Text("防止微信自动升级覆盖防撤回补丁")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    if !hasStatus {
                        ProgressView().controlSize(.small)
                    } else {
                        StatusPill(
                            tone: overallLocked ? .good : (state.lockStatus?.overall == "unlocked" ? .neutral : .warn),
                            text: overallLocked ? "三层全锁" : (state.lockStatus?.overall == "unlocked" ? "未封锁" : "部分封锁"),
                            systemImage: overallLocked ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    }

                    IconCircleButton(
                        systemImage: "arrow.clockwise",
                        helpText: "重新检测封锁状态",
                        disabled: state.busy || !hasStatus
                    ) {
                        Task { await state.refreshLockStatus() }
                    }
                }

                Rectangle()
                    .fill(Theme.subtleDivider)
                    .frame(height: 1)

                // Layer rows
                lockRow(
                    icon: "shippingbox",
                    title: "App 包锁",
                    subtitle: state.lockStatus?.appPath ?? "—",
                    locked: state.lockStatus?.appLocked ?? false,
                    exists: true
                )
                lockRow(
                    icon: "arrow.down.doc",
                    title: "更新缓存锁",
                    subtitle: state.lockStatus?.sparkleCachePath ?? "—",
                    locked: state.lockStatus?.sparkleCacheLocked ?? false,
                    exists: state.lockStatus?.sparkleCacheExists ?? false
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "globe")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text("hosts 域名封锁")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        Text((state.lockStatus?.hostsPath ?? "/etc/hosts"))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if let domains = state.lockStatus?.requestedDomains, !domains.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(domains, id: \.self) { domain in
                                StatusPill(
                                    tone: domainPillTone(for: domain),
                                    text: domain,
                                    systemImage: domainPillTone(for: domain) == .good ? "checkmark" : "xmark")
                            }
                        }
                    } else {
                        Text("暂无封锁域名")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func lockRow(icon: String, title: String, subtitle: String, locked: Bool, exists: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 8)

            StatusPill(
                tone: locked ? .good : (exists ? .warn : .neutral),
                text: locked ? "已锁" : (exists ? "未锁" : "未创建"),
                systemImage: locked ? "lock.fill" : "lock.open")
        }
    }

    // MARK: - Card 2: Action

    private var actionCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(overallLocked ? "微信更新已被完全封锁" : "封锁微信自动更新")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(overallLocked
                             ? "如需升级微信或重打补丁，先点「解除封锁」"
                             : "一键封锁更新探测、下载与安装三条链路")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if state.busy {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(state.busyMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        HStack(spacing: 8) {
                            if overallLocked {
                                Button(role: .destructive) {
                                    isConfirmingUnlock = true
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "lock.open")
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Text("解除封锁")
                                    }
                                }
                                .buttonStyle(CompactPrimaryPillButtonStyle(variant: .amber))
                                .fixedSize(horizontal: true, vertical: false)
                                .disabled(state.busy)
                            } else {
                                Button {
                                    Task { await state.setUpdaterLock(true) }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "lock")
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Text("一键加锁")
                                    }
                                }
                                .buttonStyle(CompactPrimaryPillButtonStyle(variant: .emerald))
                                .fixedSize(horizontal: true, vertical: false)
                                .disabled(state.busy)
                            }
                        }
                    }
                }

                Text("操作需要管理员密码（修改 /etc/hosts 与文件锁标志）。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .confirmationDialog(
            "确定要解除微信更新封锁吗？",
            isPresented: $isConfirmingUnlock,
            titleVisibility: .visible
        ) {
            Button("解除封锁", role: .destructive) {
                Task { await state.setUpdaterLock(false) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("解除后微信将恢复自动更新，下次升级会同时抹掉防撤回补丁。")
        }
    }

    // MARK: - Card 3: Explanation

    private var explanationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(
                    text: "封锁原理与注意事项",
                    subtitle: "微信会无视系统设置强制预下载并安装最新版，本功能从三个层面物理拦截"
                )

                VStack(alignment: .leading, spacing: 6) {
                    explanationRow(
                        icon: "globe.badge.chevron.backward",
                        text: "hosts 层：更新服务器域名指向 127.0.0.1，探测与下载请求直接失败")
                    explanationRow(
                        icon: "arrow.down.doc",
                        text: "缓存层：Sparkle 下载缓存目录加 immutable 锁，更新包无法落盘")
                    explanationRow(
                        icon: "shippingbox",
                        text: "安装层：整个微信 App 包加 immutable 锁，连删除和替换都被拒绝")
                    explanationRow(
                        icon: "exclamationmark.triangle",
                        text: "副作用：表情商店与部分插件走同一 CDN，封锁期间这些内容的下载可能失败",
                        tint: Theme.amber)
                    explanationRow(
                        icon: "plus.square.on.square",
                        text: "微信多开分身创建时已移除更新器的特权安装服务，天然免疫，无需封锁")
                }
            }
        }
    }

    private func explanationRow(icon: String, text: String, tint: Color = .secondary) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(tint == .secondary ? Theme.accent : tint)
                .frame(width: 14, alignment: .center)
                .padding(.top, 1.5)
            Text(text)
                .font(.caption)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
