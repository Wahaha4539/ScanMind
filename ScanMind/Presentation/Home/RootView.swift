import SwiftData
import SwiftUI

/// 文档库首页。
///
/// 以卡片列表或网格展示本地文档，支持按更新时间/标题排序、系统分类和标签筛选。
struct RootView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \ScanDocument.updatedAt, order: .reverse) private var documents: [ScanDocument]
    @Query(sort: \DocumentTag.name, order: .forward) private var allTags: [DocumentTag]

    @State private var displayMode: DocumentLibraryDisplayMode = .list
    @State private var sortOption: DocumentLibrarySortOption = .updatedAt
    @State private var selectedCategoryID: String?
    @State private var selectedTagID: UUID?
    @State private var isShowingInitialSkeleton = true
    @State private var isTagFilterPresented = false
    @State private var isStarErrorPresented = false
    @State private var starErrorMessage = ""

    private let fileStore = try? LocalFileStore()

    private var activeDocuments: [ScanDocument] {
        documents.filter { !$0.isDeleted }
    }

    private var availableTags: [DocumentTag] {
        allTags.filter { !$0.name.isEmpty }
    }

    private var visibleDocuments: [ScanDocument] {
        let filteredDocuments = activeDocuments.filter { document in
            let matchesCategory: Bool
            if let selectedCategoryID {
                matchesCategory = document.categoryId == selectedCategoryID
            } else {
                matchesCategory = true
            }

            let matchesTag: Bool
            if let selectedTagID {
                // 标签关系是可选的筛选条件；只要文档挂载了当前标签就展示。
                matchesTag = document.tags.contains { $0.id == selectedTagID }
            } else {
                matchesTag = true
            }

            return matchesCategory && matchesTag
        }

        switch sortOption {
        case .updatedAt:
            return filteredDocuments.sorted { $0.updatedAt > $1.updatedAt }
        case .title:
            return filteredDocuments.sorted { left, right in
                left.title.localizedStandardCompare(right.title) == .orderedAscending
            }
        }
    }

    private var selectedTagName: String? {
        guard let selectedTagID else { return nil }
        return availableTags.first { $0.id == selectedTagID }?.name
    }

    private var tagDocumentCounts: [UUID: Int] {
        activeDocuments.reduce(into: [:]) { counts, document in
            for tag in document.tags where !tag.name.isEmpty {
                counts[tag.id, default: 0] += 1
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.large) {
                    DocumentLibraryHeader(documentCount: visibleDocuments.count)
                    DocumentCategoryFilterBar(selectedCategoryID: $selectedCategoryID)
                    DocumentTagFilterBar(
                        selectedTagName: selectedTagName,
                        hasSelectedTag: selectedTagID != nil,
                        tagCount: availableTags.count,
                        onPresentFilter: { isTagFilterPresented = true },
                        onClearFilter: { selectedTagID = nil }
                    )

                    if isShowingInitialSkeleton {
                        DocumentLibrarySkeletonList()
                    } else if visibleDocuments.isEmpty {
                        emptyState
                    } else if displayMode == .list {
                        listContent
                    } else {
                        gridContent
                    }
                }
                .padding(DesignTokens.Spacing.medium)
            }
            .background(DesignTokens.ColorToken.pageBackground.ignoresSafeArea())
            .navigationTitle("文档库")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        SearchView()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("搜索文档")

                    sortMenu

                    Button {
                        displayMode.toggle()
                    } label: {
                        Image(systemName: displayMode.toggleSystemImage)
                    }
                    .accessibilityLabel(displayMode.toggleAccessibilityLabel)
                }
            }
            .sheet(isPresented: $isTagFilterPresented) {
                DocumentTagFilterSheet(
                    tags: availableTags,
                    selectedTagID: $selectedTagID,
                    documentCountsByTagID: tagDocumentCounts
                )
                .presentationDetents([.medium, .large])
            }
            .alert("星标更新失败", isPresented: $isStarErrorPresented) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(starErrorMessage)
            }
            .task {
                await finishInitialLoadingSkeleton()
            }
        }
    }

    private var listContent: some View {
        LazyVStack(spacing: DesignTokens.Spacing.medium) {
            ForEach(visibleDocuments) { document in
                NavigationLink {
                    DocumentDetailView(document: document)
                } label: {
                    DocumentLibraryListCard(
                        document: document,
                        thumbnailURL: thumbnailURL(for: document),
                        categoryName: DocumentLibraryCategoryCatalog.name(for: document.categoryId)
                    )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    starActionButton(for: document)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    starActionButton(for: document)
                        .tint(.yellow)
                }
            }
        }
    }

    private var gridContent: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 150), spacing: DesignTokens.Spacing.medium)],
            spacing: DesignTokens.Spacing.medium
        ) {
            ForEach(visibleDocuments) { document in
                NavigationLink {
                    DocumentDetailView(document: document)
                } label: {
                    DocumentLibraryGridCard(
                        document: document,
                        thumbnailURL: thumbnailURL(for: document),
                        categoryName: DocumentLibraryCategoryCatalog.name(for: document.categoryId)
                    )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    starActionButton(for: document)
                }
            }
        }
    }

    /// 创建收藏/取消收藏操作按钮。
    ///
    /// 同一按钮复用于长按菜单和列表滑动操作，确保两个入口执行完全一致的持久化逻辑。
    private func starActionButton(for document: ScanDocument) -> some View {
        Button {
            toggleStarred(for: document)
        } label: {
            Label(document.isStarred ? "取消星标" : "收藏", systemImage: document.isStarred ? "star.slash" : "star")
        }
    }

    /// 切换文档星标并保存到 SwiftData。
    ///
    /// 保存失败时回滚本次 UI 修改，避免列表显示与持久化状态不一致。
    private func toggleStarred(for document: ScanDocument) {
        let originalIsStarred = document.isStarred
        let originalUpdatedAt = document.updatedAt
        let originalSyncStatus = document.syncStatus

        document.isStarred.toggle()
        document.touch()
        document.markNeedsCloudSync()

        do {
            try modelContext.save()
        } catch {
            document.isStarred = originalIsStarred
            document.updatedAt = originalUpdatedAt
            document.syncStatus = originalSyncStatus
            starErrorMessage = "无法更新“\(document.title)”的星标状态，请稍后重试。"
            isStarErrorPresented = true
        }
    }

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.medium) {
            if selectedCategoryID == nil && selectedTagID == nil {
                ContentUnavailableView(
                    "暂无扫描文档",
                    systemImage: "doc.text.viewfinder",
                    description: Text("前往“扫描”Tab 创建第一份文档，保存后会出现在这里。")
                )
            } else {
                ContentUnavailableView(
                    "当前筛选暂无文档",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("可以清除分类或标签筛选，查看其他文档。")
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignTokens.Spacing.large)
        .background(
            DesignTokens.ColorToken.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }

    private var sortMenu: some View {
        Menu {
            Picker("排序", selection: $sortOption) {
                ForEach(DocumentLibrarySortOption.allCases) { option in
                    Label(option.title, systemImage: option.systemImage)
                        .tag(option)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("排序")
    }

    /// 将文档缩略图相对路径解析成可读取的本地 URL。
    private func thumbnailURL(for document: ScanDocument) -> URL? {
        guard let thumbnailPath = document.thumbnailPath else { return nil }
        return fileStore?.url(for: thumbnailPath)
    }

    /// 保留一个极短的初始骨架屏窗口，避免 SwiftData 首次查询时列表区域闪烁空白。
    private func finishInitialLoadingSkeleton() async {
        guard isShowingInitialSkeleton else { return }
        try? await Task.sleep(nanoseconds: 250_000_000)
        isShowingInitialSkeleton = false
    }
}

/// 文档库顶部摘要。
private struct DocumentLibraryHeader: View {
    let documentCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xSmall) {
            Text("本地文档")
                .font(DesignTokens.FontToken.title)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            Text("共 \(documentCount) 份文档。可按分类筛选，或切换列表/网格查看封面。")
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 文档库分类筛选条。
private struct DocumentCategoryFilterBar: View {
    @Binding var selectedCategoryID: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DesignTokens.Spacing.small) {
                ForEach(DocumentLibraryCategoryCatalog.options) { option in
                    Button {
                        selectedCategoryID = option.id
                    } label: {
                        Label(option.name, systemImage: option.iconName)
                            .font(DesignTokens.FontToken.caption.bold())
                            .padding(.horizontal, DesignTokens.Spacing.small)
                            .padding(.vertical, DesignTokens.Spacing.xSmall)
                            .background(chipBackground(isSelected: selectedCategoryID == option.id), in: Capsule())
                            .foregroundStyle(chipForeground(isSelected: selectedCategoryID == option.id))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, DesignTokens.Spacing.xxSmall)
        }
    }

    private func chipBackground(isSelected: Bool) -> Color {
        isSelected ? DesignTokens.ColorToken.accent : DesignTokens.ColorToken.cardBackground
    }

    private func chipForeground(isSelected: Bool) -> Color {
        isSelected ? .white : DesignTokens.ColorToken.primaryText
    }
}

/// 文档库标签筛选入口条。
///
/// 展示当前标签筛选状态，并把具体标签选择放到弹窗中，避免首页横向筛选区过于拥挤。
private struct DocumentTagFilterBar: View {
    let selectedTagName: String?
    let hasSelectedTag: Bool
    let tagCount: Int
    let onPresentFilter: () -> Void
    let onClearFilter: () -> Void

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.small) {
            Button(action: onPresentFilter) {
                Label(buttonTitle, systemImage: "tag")
                    .font(DesignTokens.FontToken.caption.bold())
                    .padding(.horizontal, DesignTokens.Spacing.small)
                    .padding(.vertical, DesignTokens.Spacing.xSmall)
                    .background(buttonBackground, in: Capsule())
                    .foregroundStyle(buttonForeground)
            }
            .buttonStyle(.plain)
            .disabled(tagCount == 0 && !hasSelectedTag)
            .accessibilityLabel("打开标签筛选")

            if hasSelectedTag {
                Button(action: onClearFilter) {
                    Label("清除标签", systemImage: "xmark.circle.fill")
                        .font(DesignTokens.FontToken.caption.bold())
                        .labelStyle(.iconOnly)
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除标签筛选")
            }

            Spacer(minLength: DesignTokens.Spacing.small)

            Text("\(tagCount) 个标签")
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
    }

    private var buttonTitle: String {
        if hasSelectedTag {
            return "标签：\(selectedTagName ?? "已失效")"
        }

        return tagCount == 0 ? "暂无标签" : "按标签筛选"
    }

    private var buttonBackground: Color {
        hasSelectedTag ? DesignTokens.ColorToken.accent : DesignTokens.ColorToken.cardBackground
    }

    private var buttonForeground: Color {
        hasSelectedTag ? .white : DesignTokens.ColorToken.primaryText
    }
}

/// 标签筛选弹窗。
///
/// 用户选择标签后立即回写绑定并关闭弹窗；“全部标签”用于清除筛选，不修改任何文档数据。
private struct DocumentTagFilterSheet: View {
    let tags: [DocumentTag]
    @Binding var selectedTagID: UUID?
    let documentCountsByTagID: [UUID: Int]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button {
                    selectedTagID = nil
                    dismiss()
                } label: {
                    DocumentTagFilterRow(
                        title: "全部标签",
                        subtitle: "显示所有标签和未打标签的文档",
                        systemImage: "tray.full",
                        isSelected: selectedTagID == nil
                    )
                }

                if tags.isEmpty {
                    ContentUnavailableView(
                        "暂无标签",
                        systemImage: "tag",
                        description: Text("给文档添加标签后，可在这里快速筛选。")
                    )
                } else {
                    Section("可用标签") {
                        ForEach(tags) { tag in
                            Button {
                                selectedTagID = tag.id
                                dismiss()
                            } label: {
                                DocumentTagFilterRow(
                                    title: tag.name,
                                    subtitle: "\(documentCountsByTagID[tag.id, default: 0]) 份文档",
                                    systemImage: "tag",
                                    isSelected: selectedTagID == tag.id
                                )
                            }
                        }
                    }
                }
            }
            .navigationTitle("标签筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
}

/// 标签筛选弹窗中的单行展示组件。
private struct DocumentTagFilterRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.small) {
            Image(systemName: systemImage)
                .foregroundStyle(DesignTokens.ColorToken.accent)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                Text(title)
                    .font(DesignTokens.FontToken.body)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)

                Text(subtitle)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DesignTokens.ColorToken.accent)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 文档库加载骨架屏。
///
/// 使用静态占位卡片覆盖首次 SwiftData 查询的短暂空窗，避免大量文档冷启动时界面跳变。
private struct DocumentLibrarySkeletonList: View {
    var body: some View {
        VStack(spacing: DesignTokens.Spacing.medium) {
            ForEach(0..<4, id: \.self) { _ in
                DocumentLibrarySkeletonCard()
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityLabel("正在加载文档")
    }
}

/// 文档库骨架卡片。
private struct DocumentLibrarySkeletonCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.medium) {
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                .fill(DesignTokens.ColorToken.cardBackground)
                .frame(width: 64, height: 90)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.small) {
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.small)
                    .fill(DesignTokens.ColorToken.cardBackground)
                    .frame(height: 16)

                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.small)
                    .fill(DesignTokens.ColorToken.cardBackground)
                    .frame(width: 180, height: 12)

                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.small)
                    .fill(DesignTokens.ColorToken.cardBackground)
                    .frame(width: 120, height: 12)
            }

            Spacer(minLength: DesignTokens.Spacing.small)
        }
        .padding(DesignTokens.Spacing.medium)
        .background(
            DesignTokens.ColorToken.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }
}

/// 文档库分类轻量目录。
///
/// UI 层使用值类型目录，避免为了展示筛选 chip 频繁创建未插入上下文的 SwiftData `DocumentCategory` 对象。
private enum DocumentLibraryCategoryCatalog {
    static let options: [DocumentCategoryFilterOption] = [
        DocumentCategoryFilterOption(id: nil, name: "全部", iconName: "tray.full"),
        DocumentCategoryFilterOption(id: "receipt", name: "收据/小票", iconName: "receipt"),
        DocumentCategoryFilterOption(id: "invoice", name: "发票", iconName: "doc.text"),
        DocumentCategoryFilterOption(id: "contract", name: "合同/协议", iconName: "doc.plaintext"),
        DocumentCategoryFilterOption(id: "certificate", name: "证件/证书", iconName: "checkmark.seal"),
        DocumentCategoryFilterOption(id: "insurance", name: "保险/保单", iconName: "shield"),
        DocumentCategoryFilterOption(id: "tax", name: "税务/财务", iconName: "yensign.circle"),
        DocumentCategoryFilterOption(id: "bank", name: "银行/账单", iconName: "building.columns"),
        DocumentCategoryFilterOption(id: "medical", name: "医疗资料", iconName: "cross.case"),
        DocumentCategoryFilterOption(id: "education", name: "学习/证书", iconName: "graduationcap"),
        DocumentCategoryFilterOption(id: "travel", name: "旅行/票据", iconName: "airplane"),
        DocumentCategoryFilterOption(id: "home", name: "房屋/家庭", iconName: "house"),
        DocumentCategoryFilterOption(id: "other", name: "其他", iconName: "folder")
    ]

    static func name(for categoryID: String) -> String {
        options.first { $0.id == categoryID }?.name ?? "其他"
    }

    static var editableOptions: [DocumentCategoryFilterOption] {
        options.filter { $0.id != nil }
    }
}

/// 分类筛选项。
private struct DocumentCategoryFilterOption: Identifiable, Equatable {
    let id: String?
    let name: String
    let iconName: String
}

/// 文档库列表卡片。
private struct DocumentLibraryListCard: View {
    let document: ScanDocument
    let thumbnailURL: URL?
    let categoryName: String

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.medium) {
            DocumentThumbnailView(thumbnailURL: thumbnailURL, width: 64, height: 90)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xSmall) {
                DocumentLibraryCardTitle(document: document)
                DocumentLibraryCardMetadata(document: document, categoryName: categoryName)
            }

            Spacer(minLength: DesignTokens.Spacing.small)

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
        .padding(DesignTokens.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            DesignTokens.ColorToken.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }
}

/// 文档库网格卡片。
private struct DocumentLibraryGridCard: View {
    let document: ScanDocument
    let thumbnailURL: URL?
    let categoryName: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.small) {
            DocumentThumbnailView(thumbnailURL: thumbnailURL, width: nil, height: 150)
                .frame(maxWidth: .infinity)

            DocumentLibraryCardTitle(document: document)
            DocumentLibraryCardMetadata(document: document, categoryName: categoryName)
        }
        .padding(DesignTokens.Spacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            DesignTokens.ColorToken.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }
}

/// 文档卡片标题区。
private struct DocumentLibraryCardTitle: View {
    let document: ScanDocument

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.xSmall) {
            Text(document.title)
                .font(DesignTokens.FontToken.headline)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)
                .lineLimit(2)

            if document.isStarred {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }
        }
    }
}

/// 文档卡片元信息区。
private struct DocumentLibraryCardMetadata: View {
    let document: ScanDocument
    let categoryName: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
            Text("\(categoryName) · \(documentSubtitle)")
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                .lineLimit(1)

            Text(document.updatedAt.formatted(date: .abbreviated, time: .shortened))
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                .lineLimit(1)

            Label(document.syncStatus.title, systemImage: document.syncStatus.systemImage)
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(document.syncStatus == .failed ? .red : DesignTokens.ColorToken.secondaryText)
                .lineLimit(1)
        }
    }

    private var documentSubtitle: String {
        if document.pageCount > 0 {
            return "\(document.pageCount) 页 · \(document.status.title)"
        }
        return "\(document.source.title) · \(document.status.title)"
    }
}

/// 文档库展示模式。
private enum DocumentLibraryDisplayMode: Equatable {
    case list
    case grid

    var toggleSystemImage: String {
        switch self {
        case .list:
            return "square.grid.2x2"
        case .grid:
            return "list.bullet"
        }
    }

    var toggleAccessibilityLabel: String {
        switch self {
        case .list:
            return "切换到网格视图"
        case .grid:
            return "切换到列表视图"
        }
    }

    mutating func toggle() {
        self = self == .list ? .grid : .list
    }
}

/// 文档库排序方式。
private enum DocumentLibrarySortOption: CaseIterable, Hashable, Identifiable {
    case updatedAt
    case title

    var id: Self { self }

    var title: String {
        switch self {
        case .updatedAt:
            return "按时间"
        case .title:
            return "按标题"
        }
    }

    var systemImage: String {
        switch self {
        case .updatedAt:
            return "clock"
        case .title:
            return "textformat"
        }
    }
}

/// 首页文档封面缩略图。
///
/// 文件缺失时显示明确占位，避免列表中出现空白卡片。
private struct DocumentThumbnailView: View {
    let thumbnailURL: URL?
    let width: CGFloat?
    let height: CGFloat

    var body: some View {
        AsyncImage(url: thumbnailURL) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                placeholder
            }
        }
        .frame(width: width, height: height)
        .background(DesignTokens.ColorToken.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Image(systemName: "doc.text")
            .font(.title2)
            .foregroundStyle(DesignTokens.ColorToken.secondaryText)
    }
}

/// 文档详情页。
///
/// 展示 PDF 入口、OCR 预览和基础元信息，并支持编辑标题、分类与标签。
struct DocumentDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DocumentTag.name, order: .forward) private var allTags: [DocumentTag]

    let document: ScanDocument
    @State private var isShareSheetPresented = false
    @State private var isEditingTitle = false
    @State private var draftTitle = ""
    @State private var isTitleErrorPresented = false
    @State private var titleErrorMessage = ""
    @State private var isEditingCategory = false
    @State private var isCategoryErrorPresented = false
    @State private var categoryErrorMessage = ""
    @State private var isEditingTags = false
    @State private var draftTagIDs: Set<UUID> = []
    @State private var draftNewTagName = ""
    @State private var isTagErrorPresented = false
    @State private var tagErrorMessage = ""
    @State private var isDeleteConfirmationPresented = false
    @State private var isDeleteErrorPresented = false
    @State private var deleteErrorMessage = ""

    private let fileStore = try? LocalFileStore()

    /// 创建文档详情页。
    ///
    /// - Parameter document: 需要展示和编辑的 SwiftData 文档对象。
    init(document: ScanDocument) {
        self.document = document
    }

    private var availableTags: [DocumentTag] {
        allTags.filter { !$0.name.isEmpty }
    }

    var body: some View {
        List {
            Section("PDF") {
                if let pdfURL {
                    NavigationLink {
                        PDFPreviewView(pdfURL: pdfURL)
                            .navigationTitle(document.title)
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("预览 PDF", systemImage: "doc.richtext")
                    }

                    Button {
                        isShareSheetPresented = true
                    } label: {
                        Label("分享 PDF", systemImage: "square.and.arrow.up")
                    }
                } else {
                    ContentUnavailableView(
                        "暂无 PDF 文件",
                        systemImage: "doc.badge.plus",
                        description: Text("保存扫描结果后会在这里显示 PDF 预览入口。")
                    )
                }
            }

            Section("基本信息") {
                Button {
                    draftTitle = document.title
                    isEditingTitle = true
                } label: {
                    LabeledContent("标题", value: document.title)
                }
                LabeledContent("状态", value: document.status.title)
                LabeledContent("同步", value: document.syncStatus.title)
                LabeledContent("来源", value: document.source.title)
                Button {
                    isEditingCategory = true
                } label: {
                    LabeledContent("分类", value: DocumentLibraryCategoryCatalog.name(for: document.categoryId))
                }
                Button {
                    beginTagEditing()
                } label: {
                    LabeledContent("标签", value: tagSummary)
                }
                LabeledContent("星标", value: document.isStarred ? "已收藏" : "未收藏")
                LabeledContent("页数", value: "\(document.pageCount)")
                if let documentDate = document.documentDate {
                    LabeledContent("文档日期", value: documentDate.formatted(date: .abbreviated, time: .omitted))
                }
                LabeledContent("创建时间", value: document.createdAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("更新时间", value: document.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }

            DocumentOCRProgressSection(document: document)

            Section("OCR 预览") {
                Text(ocrPreviewText)
                    .foregroundStyle(document.fullTextPreview.isEmpty ? .secondary : .primary)

                NavigationLink {
                    OCRTextDetailView(document: document)
                } label: {
                    Label("查看全文并复制", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(document.fullTextPreview.isEmpty)
            }
        }
        .navigationTitle(document.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        draftTitle = document.title
                        isEditingTitle = true
                    } label: {
                        Label("编辑标题", systemImage: "pencil")
                    }

                    Button {
                        isEditingCategory = true
                    } label: {
                        Label("编辑分类", systemImage: "folder")
                    }

                    Button {
                        beginTagEditing()
                    } label: {
                        Label("编辑标签", systemImage: "tag")
                    }

                    Button(role: .destructive) {
                        isDeleteConfirmationPresented = true
                    } label: {
                        Label("删除文档", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
            }
        }
        .sheet(isPresented: $isShareSheetPresented) {
            if let pdfURL {
                PDFShareSheet(pdfURL: pdfURL)
            }
        }
        .sheet(isPresented: $isEditingTitle) {
            DocumentTitleEditSheet(
                title: $draftTitle,
                onCancel: { isEditingTitle = false },
                onSave: saveTitle
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $isEditingCategory) {
            DocumentCategoryEditSheet(
                options: DocumentLibraryCategoryCatalog.editableOptions,
                selectedCategoryID: document.categoryId,
                onCancel: { isEditingCategory = false },
                onSelect: saveCategory
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $isEditingTags) {
            DocumentTagEditSheet(
                tags: availableTags,
                selectedTagIDs: $draftTagIDs,
                newTagName: $draftNewTagName,
                onCancel: { isEditingTags = false },
                onSave: saveTags
            )
            .presentationDetents([.medium, .large])
        }
        .alert("标题保存失败", isPresented: $isTitleErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(titleErrorMessage)
        }
        .alert("分类保存失败", isPresented: $isCategoryErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(categoryErrorMessage)
        }
        .alert("标签保存失败", isPresented: $isTagErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(tagErrorMessage)
        }
        .confirmationDialog("删除文档？", isPresented: $isDeleteConfirmationPresented, titleVisibility: .visible) {
            Button("移到回收站", role: .destructive, action: softDeleteDocument)
            Button("取消", role: .cancel) { }
        } message: {
            Text("删除后会进入回收站，30 天后可被自动清理。")
        }
        .alert("删除失败", isPresented: $isDeleteErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(deleteErrorMessage)
        }
    }

    /// 将文档 PDF 相对路径解析为本地 URL。
    private var pdfURL: URL? {
        guard let localPDFPath = document.localPDFPath else { return nil }
        return fileStore?.url(for: localPDFPath)
    }

    /// 汇总当前文档标签，供详情页元信息展示。
    private var tagSummary: String {
        let names = document.tagNames
        return names.isEmpty ? "未添加" : names.joined(separator: "、")
    }

    /// OCR 文本展示兜底，避免无识别结果时详情页留白。
    private var ocrPreviewText: String {
        document.fullTextPreview.isEmpty ? "尚未识别文本" : document.fullTextPreview
    }

    /// 打开标签编辑前同步当前关系，避免复用上一次弹窗草稿。
    private func beginTagEditing() {
        draftTagIDs = Set(document.tags.map(\.id))
        draftNewTagName = ""
        isEditingTags = true
    }

    /// 校验并保存文档标题。
    ///
    /// 空标题会直接提示用户；持久化失败时回滚到旧值，避免详情页展示未保存的数据。
    private func saveTitle() {
        let trimmedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            titleErrorMessage = "标题不能为空。"
            isTitleErrorPresented = true
            return
        }

        let originalTitle = document.title
        let originalUpdatedAt = document.updatedAt
        let originalSyncStatus = document.syncStatus
        document.title = trimmedTitle
        document.touch()
        document.markNeedsCloudSync()

        do {
            try modelContext.save()
            isEditingTitle = false
        } catch {
            document.title = originalTitle
            document.updatedAt = originalUpdatedAt
            document.syncStatus = originalSyncStatus
            titleErrorMessage = "无法保存新标题，请稍后重试。"
            isTitleErrorPresented = true
        }
    }

    /// 保存用户选择的分类。
    ///
    /// 仅在分类发生变化时写入 SwiftData；保存失败会回滚旧分类和更新时间。
    private func saveCategory(_ categoryID: String) {
        guard categoryID != document.categoryId else {
            isEditingCategory = false
            return
        }

        let originalCategoryID = document.categoryId
        let originalUpdatedAt = document.updatedAt
        let originalSyncStatus = document.syncStatus
        document.categoryId = categoryID
        document.touch()
        document.markNeedsCloudSync()

        do {
            try modelContext.save()
            let suggestedResult = DocumentClassificationResult(
                categoryID: originalCategoryID,
                title: document.title,
                tags: document.tagNames,
                documentDate: document.documentDate,
                confidence: 0,
                reason: "详情页手动分类纠正"
            )
            ClassificationFeedbackAnalytics.recordCorrection(
                documentID: document.id,
                suggestedResult: suggestedResult,
                correctedCategoryID: categoryID,
                correctedTitle: document.title,
                source: "document_detail"
            )
            isEditingCategory = false
        } catch {
            document.categoryId = originalCategoryID
            document.updatedAt = originalUpdatedAt
            document.syncStatus = originalSyncStatus
            categoryErrorMessage = "无法保存新分类，请稍后重试。"
            isCategoryErrorPresented = true
        }
    }

    /// 保存用户选择和新增的标签。
    ///
    /// 新标签会先插入 SwiftData 再挂到当前文档；如果保存失败，会回滚文档关系、更新时间和标签使用次数。
    private func saveTags() {
        let trimmedNewTagName = draftNewTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalTags = document.tags
        let originalUpdatedAt = document.updatedAt
        let originalSyncStatus = document.syncStatus
        let originalUsageCounts = Dictionary(uniqueKeysWithValues: allTags.map { ($0.id, $0.usageCount) })
        var createdTags: [DocumentTag] = []

        var targetTags = availableTags.filter { draftTagIDs.contains($0.id) }
        if !trimmedNewTagName.isEmpty {
            if let existingTag = availableTags.first(where: { tag in
                tag.name.caseInsensitiveCompare(trimmedNewTagName) == .orderedSame
            }) {
                if !targetTags.contains(where: { $0.id == existingTag.id }) {
                    targetTags.append(existingTag)
                }
            } else {
                let newTag = DocumentTag(name: trimmedNewTagName)
                modelContext.insert(newTag)
                targetTags.append(newTag)
                createdTags.append(newTag)
            }
        }

        let originalTagIDs = Set(originalTags.map(\.id))
        let targetTagIDs = Set(targetTags.map(\.id))
        guard originalTagIDs != targetTagIDs else {
            isEditingTags = false
            draftNewTagName = ""
            return
        }

        // 固定关系顺序，避免详情页标签摘要在保存后出现随机排序。
        document.tags = targetTags.sorted { left, right in
            left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
        updateTagUsageCounts(from: originalTags, to: document.tags)
        document.touch()
        document.markNeedsCloudSync()

        do {
            try modelContext.save()
            draftTagIDs = Set(document.tags.map(\.id))
            draftNewTagName = ""
            isEditingTags = false
        } catch {
            document.tags = originalTags
            document.updatedAt = originalUpdatedAt
            document.syncStatus = originalSyncStatus

            for tag in allTags {
                if let originalUsageCount = originalUsageCounts[tag.id] {
                    tag.usageCount = originalUsageCount
                }
            }

            // 新建标签只属于本次未完成事务，保存失败时删除，避免下次打开弹窗看到孤儿标签。
            for tag in createdTags {
                modelContext.delete(tag)
            }

            tagErrorMessage = "无法保存标签，请稍后重试。"
            isTagErrorPresented = true
        }
    }

    /// 根据本次文档标签增删调整标签使用次数。
    private func updateTagUsageCounts(from oldTags: [DocumentTag], to newTags: [DocumentTag]) {
        let oldTagIDs = Set(oldTags.map(\.id))
        let newTagIDs = Set(newTags.map(\.id))

        for tag in oldTags where !newTagIDs.contains(tag.id) {
            tag.usageCount = max(0, tag.usageCount - 1)
        }

        for tag in newTags where !oldTagIDs.contains(tag.id) {
            tag.usageCount += 1
        }
    }

    /// 将当前文档软删除到回收站。
    ///
    /// 只修改数据库状态，不删除文件目录；保存失败时回滚状态，避免文档从列表消失但未真正持久化。
    private func softDeleteDocument() {
        let originalIsDeleted = document.isDeleted
        let originalDeletedAt = document.deletedAt
        let originalUpdatedAt = document.updatedAt
        let originalSyncStatus = document.syncStatus

        document.isDeleted = true
        document.deletedAt = Date()
        document.touch()
        document.markNeedsCloudSync()

        do {
            try modelContext.save()
            dismiss()
        } catch {
            document.isDeleted = originalIsDeleted
            document.deletedAt = originalDeletedAt
            document.updatedAt = originalUpdatedAt
            document.syncStatus = originalSyncStatus
            deleteErrorMessage = "无法删除“\(document.title)”，请稍后重试。"
            isDeleteErrorPresented = true
        }
    }
}

/// 文档标题编辑弹窗。
///
/// 只负责收集用户输入和触发回调；实际校验与 SwiftData 保存由详情页执行。
private struct DocumentTitleEditSheet: View {
    @Binding var title: String
    let onCancel: () -> Void
    let onSave: () -> Void

    @FocusState private var isTitleFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("文档标题") {
                    TextField("输入标题", text: $title)
                        .focused($isTitleFocused)
                        .submitLabel(.done)
                        .onSubmit(onSave)
                } footer: {
                    Text("标题会显示在文档库、详情页和分享时的导航栏中。")
                }
            }
            .navigationTitle("编辑标题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消", action: onCancel)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存", action: onSave)
                }
            }
            .onAppear {
                isTitleFocused = true
            }
        }
    }
}

/// 文档分类编辑弹窗。
///
/// 用户点选分类后立即触发保存，取消按钮只关闭弹窗，不修改文档数据。
private struct DocumentCategoryEditSheet: View {
    let options: [DocumentCategoryFilterOption]
    let selectedCategoryID: String
    let onCancel: () -> Void
    let onSelect: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("系统分类") {
                    ForEach(options) { option in
                        if let categoryID = option.id {
                            Button {
                                onSelect(categoryID)
                            } label: {
                                DocumentCategoryEditRow(
                                    option: option,
                                    isSelected: selectedCategoryID == categoryID
                                )
                            }
                        }
                    }
                }
            }
            .navigationTitle("编辑分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消", action: onCancel)
                }
            }
        }
    }
}

/// 文档标签编辑弹窗。
///
/// 允许用户勾选已有标签，也可输入一个新标签；实际创建和保存由详情页集中处理。
private struct DocumentTagEditSheet: View {
    let tags: [DocumentTag]
    @Binding var selectedTagIDs: Set<UUID>
    @Binding var newTagName: String
    let onCancel: () -> Void
    let onSave: () -> Void

    @FocusState private var isNewTagFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("新增标签") {
                    TextField("例如：报销、客户A", text: $newTagName)
                        .focused($isNewTagFocused)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)

                    Text("保存时会自动创建新标签，并关联到当前文档。")
                        .font(DesignTokens.FontToken.caption)
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                }

                Section("已有标签") {
                    if tags.isEmpty {
                        Text("暂无可选标签，可在上方输入新标签。")
                            .font(DesignTokens.FontToken.caption)
                            .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                    } else {
                        ForEach(tags) { tag in
                            Button {
                                toggle(tagID: tag.id)
                            } label: {
                                DocumentTagEditRow(
                                    tag: tag,
                                    isSelected: selectedTagIDs.contains(tag.id)
                                )
                            }
                        }
                    }
                }
            }
            .navigationTitle("编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消", action: onCancel)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存", action: onSave)
                }
            }
        }
    }

    /// 切换已有标签的选中状态。
    private func toggle(tagID: UUID) {
        if selectedTagIDs.contains(tagID) {
            selectedTagIDs.remove(tagID)
        } else {
            selectedTagIDs.insert(tagID)
        }
    }
}

/// 标签编辑弹窗中的单行展示组件。
private struct DocumentTagEditRow: View {
    let tag: DocumentTag
    let isSelected: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.small) {
            Image(systemName: "tag")
                .foregroundStyle(DesignTokens.ColorToken.accent)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                Text(tag.name)
                    .font(DesignTokens.FontToken.body)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)

                if tag.usageCount > 0 {
                    Text("\(tag.usageCount) 份文档")
                        .font(DesignTokens.FontToken.caption)
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                }
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DesignTokens.ColorToken.accent)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 分类编辑弹窗中的单行展示组件。
private struct DocumentCategoryEditRow: View {
    let option: DocumentCategoryFilterOption
    let isSelected: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.small) {
            Image(systemName: option.iconName)
                .foregroundStyle(DesignTokens.ColorToken.accent)

            Text(option.name)
                .font(DesignTokens.FontToken.body)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            Spacer()

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DesignTokens.ColorToken.accent)
            }
        }
        .contentShape(Rectangle())
    }
}