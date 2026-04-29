import SwiftUI

/// ScanMind Pro 付费墙。
///
/// 展示触发原因、Pro 权益、月/年订阅商品、免费额度和恢复购买入口；购买结果会统一弹窗反馈。
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var entitlementManager: EntitlementManager

    let reason: PaywallTriggerReason
    @State private var selectedProductID: String?
    @State private var alert: PaywallAlert?

    /// 创建付费墙。
    ///
    /// - Parameter reason: 付费墙触发点，默认用于“我的 > Pro 订阅”的主动入口。
    init(reason: PaywallTriggerReason = .manual) {
        self.reason = reason
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.large) {
                heroSection
                entitlementStatusSection
                benefitsSection
                productsSection
                quotaSection
                subscriptionNoticeSection
            }
            .padding(DesignTokens.Spacing.medium)
        }
        .background(DesignTokens.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle("ScanMind Pro")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("关闭") { dismiss() }
            }
        }
        .task {
            entitlementManager.refreshQuota()
            await entitlementManager.loadProductsIfNeeded()
            if selectedProductID == nil {
                selectedProductID = entitlementManager.products.last?.id
            }
        }
        .alert(item: $alert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("知道了"))
            )
        }
    }

    private var heroSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.small) {
            Image(systemName: reason.systemImage)
                .font(.largeTitle)
                .foregroundStyle(DesignTokens.ColorToken.accent)

            Text(reason.title)
                .font(DesignTokens.FontToken.largeTitle)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            Text(reason.detail)
                .font(DesignTokens.FontToken.body)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.large)
        .background(
            LinearGradient(
                colors: [DesignTokens.ColorToken.accent.opacity(0.18), DesignTokens.ColorToken.cardBackground],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }

    @ViewBuilder
    private var entitlementStatusSection: some View {
        if entitlementManager.isPro {
            Label {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                    Text("Pro 已解锁")
                        .font(DesignTokens.FontToken.headline)
                    Text(activeSubscriptionText)
                        .font(DesignTokens.FontToken.caption)
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                }
            } icon: {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            }
            .padding(DesignTokens.Spacing.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignTokens.ColorToken.cardBackground, in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large))
        }
    }

    private var benefitsSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.medium) {
            Text("Pro 权益")
                .font(DesignTokens.FontToken.title)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            ForEach(ProEntitlementBenefit.allCases) { benefit in
                PaywallBenefitRow(benefit: benefit)
            }
        }
        .padding(DesignTokens.Spacing.medium)
        .background(DesignTokens.ColorToken.cardBackground, in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large))
    }

    private var productsSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.medium) {
            HStack {
                Text("选择订阅")
                    .font(DesignTokens.FontToken.title)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)
                Spacer()
                if entitlementManager.isLoadingProducts {
                    ProgressView()
                }
            }

            ForEach(entitlementManager.products) { product in
                Button {
                    selectedProductID = product.id
                } label: {
                    SubscriptionProductCard(
                        product: product,
                        isSelected: selectedProductID == product.id
                    )
                }
                .buttonStyle(.plain)
            }

            Button {
                Task { await purchaseSelectedProduct() }
            } label: {
                if entitlementManager.isPurchasing {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text(entitlementManager.isPro ? "已解锁 Pro" : "继续订阅")
                        .font(DesignTokens.FontToken.headline)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(entitlementManager.isPro || entitlementManager.isPurchasing || selectedProductID == nil)

            Button {
                Task { await restorePurchases() }
            } label: {
                Text("恢复购买")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(entitlementManager.isPurchasing)
        }
        .padding(DesignTokens.Spacing.medium)
        .background(DesignTokens.ColorToken.cardBackground, in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large))
    }

    private var quotaSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.medium) {
            Text("免费版额度")
                .font(DesignTokens.FontToken.title)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            ForEach(SubscriptionUsageFeature.allCases) { feature in
                PaywallQuotaRow(feature: feature, snapshot: entitlementManager.quotaSnapshot)
            }
        }
        .padding(DesignTokens.Spacing.medium)
        .background(DesignTokens.ColorToken.cardBackground, in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large))
    }

    private var subscriptionNoticeSection: some View {
        Text("订阅会通过你的 Apple ID 自动续订，除非在当前周期结束前至少 24 小时取消。购买确认后会向 Apple ID 账户收费，可在系统设置中管理订阅。")
            .font(DesignTokens.FontToken.caption)
            .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var activeSubscriptionText: String {
        if let expirationDate = entitlementManager.subscriptionExpirationDate {
            return "当前周期至 \(expirationDate.formatted(date: .abbreviated, time: .omitted))。"
        }
        return "当前 Apple ID 拥有有效订阅。"
    }

    private func purchaseSelectedProduct() async {
        guard let selectedProductID else { return }
        let result = await entitlementManager.purchase(productID: selectedProductID)
        alert = PaywallAlert(result: result)
    }

    private func restorePurchases() async {
        let result = await entitlementManager.restorePurchases()
        alert = PaywallAlert(result: result)
    }
}

#Preview {
    NavigationStack {
        PaywallView(reason: .manual)
    }
    .environmentObject(EntitlementManager())
}

/// 付费墙弹窗数据。
private struct PaywallAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String

    init(result: SubscriptionActionResult) {
        title = result.title
        message = result.message
    }
}

/// Pro 权益行。
private struct PaywallBenefitRow: View {
    let benefit: ProEntitlementBenefit

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.small) {
            Image(systemName: benefit.systemImage)
                .font(.headline)
                .foregroundStyle(DesignTokens.ColorToken.accent)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                Text(benefit.title)
                    .font(DesignTokens.FontToken.headline)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)
                Text(benefit.detail)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }
        }
    }
}

/// 单个订阅商品卡片。
private struct SubscriptionProductCard: View {
    let product: SubscriptionProductDisplay
    let isSelected: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.medium) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? DesignTokens.ColorToken.accent : DesignTokens.ColorToken.secondaryText)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                HStack(spacing: DesignTokens.Spacing.xSmall) {
                    Text(product.title)
                        .font(DesignTokens.FontToken.headline)
                        .foregroundStyle(DesignTokens.ColorToken.primaryText)

                    if let badgeText = product.badgeText {
                        Text(badgeText)
                            .font(DesignTokens.FontToken.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, DesignTokens.Spacing.xSmall)
                            .padding(.vertical, DesignTokens.Spacing.xxSmall)
                            .background(DesignTokens.ColorToken.accent, in: Capsule())
                    }
                }

                Text(product.periodText)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }

            Spacer()

            Text(product.priceText)
                .font(DesignTokens.FontToken.headline)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)
        }
        .padding(DesignTokens.Spacing.medium)
        .background(
            isSelected ? DesignTokens.ColorToken.accent.opacity(0.12) : DesignTokens.ColorToken.pageBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                .stroke(isSelected ? DesignTokens.ColorToken.accent : Color.black.opacity(0.06), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

/// 免费额度展示行。
private struct PaywallQuotaRow: View {
    let feature: SubscriptionUsageFeature
    let snapshot: SubscriptionQuotaSnapshot

    private var used: Int { snapshot.usedCount(for: feature) }
    private var limit: Int { snapshot.limit(for: feature) }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
            HStack {
                Text(feature.title)
                    .font(DesignTokens.FontToken.body)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)
                Spacer()
                Text("\(used)/\(limit)")
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }

            ProgressView(value: Double(min(used, limit)), total: Double(max(limit, 1)))
                .tint(snapshot.isAvailable(for: feature) ? DesignTokens.ColorToken.accent : .orange)
        }
    }
}