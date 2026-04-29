import SwiftData
import SwiftUI

/// 文档搜索页。
///
/// 通过 `.searchable` 收集关键词，并结合分类、标签和日期筛选展示本地文档搜索结果。
struct SearchView: View {
    @Query(sort: \DocumentTag.name, order: .forward) private var allTags: [DocumentTag]

    @State private var searchText = ""
    @State private var selectedCategoryID: String?
    @State private var selectedTagID: UUID?
    @State private var dateFilter: DocumentSearchDateFilter = .all
    @State private var customStartDate = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var customEndDate = Date()
    @AppStorage(PrivacySettingsKeys.recentSearches) private var recentSearchesData = "[]"

    private var availableTags: [DocumentTag] {
        allTags.filter { !$0.name.isEmpty }
    }

    private var recentSearches: [String] {
        getRecentSearches(from: recentSearchesData)
    }

    private var criteria: DocumentSearchCriteria {
        DocumentSearchCriteria(
            query: searchText,
            categoryID: selectedCategoryID,
            tagID: selectedTagID,
            dateFilter: dateFilter,
            customStartDate: customStartDate,
            customEndDate: customEndDate
        )
    }

    var body: some View {
        List {
            if criteria.trimmedQuery.isEmpty && !recentSearches.isEmpty {
                recentSearchesSection
            }

            filtersSection

            SearchResultsContent(criteria: criteria)
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索标题或 OCR 全文")
        .onSubmit(of: .search) {
            rememberSearch(searchText)
        }
    }

    private var recentSearchesSection: some View {
        Section("最近搜索") {
            ForEach(recentSearches, id: \.self) { query in
                Button {
                    searchText = query
                } label: {
                    Label(query, systemImage: "clock.arrow.circlepath")
                }
            }
        }
    }

    private var filtersSection: some View {
        Section("筛选") {
            Menu {
                Button("全部分类") {
                    selectedCategoryID = nil
                }

                ForEach(SearchCategoryCatalog.options) { option in
                    Button(option.name) {
                        selectedCategoryID = option.id
                    }
                }
            } label: {
                LabeledContent("分类", value: selectedCategoryName)
            }

            Menu {
                Button("全部标签") {
                    selectedTagID = nil
                }

                ForEach(availableTags) { tag in
                    Button(tag.name) {
                        selectedTagID = tag.id
                    }
                }
            } label: {
                LabeledContent("标签", value: selectedTagName)
            }

            Picker("日期", selection: $dateFilter) {
                ForEach(DocumentSearchDateFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }

            if dateFilter == .custom {
                DatePicker("开始日期", selection: $customStartDate, displayedComponents: .date)
                DatePicker("结束日期", selection: $customEndDate, displayedComponents: .date)
            }
        }
    }

    private var selectedCategoryName: String {
        guard let selectedCategoryID else { return "全部分类" }
        return SearchCategoryCatalog.name(for: selectedCategoryID)
    }

    private var selectedTagName: String {
        guard let selectedTagID else { return "全部标签" }
        return availableTags.first { $0.id == selectedTagID }?.name ?? "已失效"
    }

    /// 记录最近搜索关键词，最多保留 10 条。
    private func rememberSearch(_ query: String) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return }

        var searches = recentSearches.filter { $0.caseInsensitiveCompare(trimmedQuery) != .orderedSame }
        searches.insert(trimmedQuery, at: 0)
        recentSearchesData = encodeRecentSearches(Array(searches.prefix(10)))
    }
}

/// 搜索结果列表。
///
/// 标题与 OCR 全文匹配先由 SwiftData `#Predicate` 缩小候选集，标签关键词再从活动文档中补齐结果。
private struct SearchResultsContent: View {
    let criteria: DocumentSearchCriteria

    @Query private var titleAndOCRDocuments: [ScanDocument]
    @Query private var activeDocuments: [ScanDocument]

    init(criteria: DocumentSearchCriteria) {
        self.criteria = criteria

        _titleAndOCRDocuments = Query(Self.makeTitleAndOCRDescriptor(query: criteria.trimmedQuery))
        _activeDocuments = Query(Self.makeActiveDocumentsDescriptor())
    }

    var body: some View {
        Section("结果") {
            if filteredDocuments.isEmpty {
                ContentUnavailableView(
                    "没有找到相关文档",
                    systemImage: "magnifyingglass",
                    description: Text("可尝试更换关键词，或放宽分类、标签和日期筛选。")
                )
            } else {
                ForEach(filteredDocuments) { document in
                    NavigationLink {
                        DocumentDetailView(document: document)
                    } label: {
                        SearchResultRow(document: document, query: criteria.trimmedQuery)
                    }
                }
            }
        }
    }

    private var filteredDocuments: [ScanDocument] {
        candidateDocuments
            .filter { DocumentSearchMatcher.matches($0, criteria: criteria) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var candidateDocuments: [ScanDocument] {
        guard !criteria.trimmedQuery.isEmpty else { return activeDocuments }

        // 标签名无法稳定放进 SwiftData to-many Predicate，先用活动文档补齐标签文本命中的结果。
        var documentsByID = Dictionary(uniqueKeysWithValues: titleAndOCRDocuments.map { ($0.id, $0) })
        for document in activeDocuments where DocumentSearchMatcher.matchesTagText(document, query: criteria.trimmedQuery) {
            documentsByID[document.id] = document
        }
        return Array(documentsByID.values)
    }

    private static func makeActiveDocumentsDescriptor() -> FetchDescriptor<ScanDocument> {
        FetchDescriptor(
            predicate: #Predicate<ScanDocument> { document in
                document.isDeleted == false
            },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
    }

    private static func makeTitleAndOCRDescriptor(query: String) -> FetchDescriptor<ScanDocument> {
        if query.isEmpty {
            return makeActiveDocumentsDescriptor()
        }

        return FetchDescriptor(
            predicate: #Predicate<ScanDocument> { document in
                document.isDeleted == false &&
                    (document.title.localizedStandardContains(query) || document.ocrText.localizedStandardContains(query))
            },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
    }
}

/// 搜索结果行。
private struct SearchResultRow: View {
    let document: ScanDocument
    let query: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xSmall) {
            HighlightedSearchText(text: document.title, query: query)
                .font(DesignTokens.FontToken.headline)

            Text(subtitle)
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                .lineLimit(1)

            if !matchedPreview.isEmpty {
                HighlightedSearchText(text: matchedPreview, query: query)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, DesignTokens.Spacing.xxSmall)
    }

    private var subtitle: String {
        let updatedAt = document.updatedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(SearchCategoryCatalog.name(for: document.categoryId)) · \(document.status.title) · \(updatedAt)"
    }

    private var matchedPreview: String {
        if query.isEmpty {
            return document.fullTextPreview
        }

        if let tag = document.tagNames.first(where: { $0.localizedStandardContains(query) }) {
            return "标签：\(tag)"
        }

        return document.fullTextPreview
    }
}

/// 关键词高亮文本。
private struct HighlightedSearchText: View {
    let text: String
    let query: String

    var body: some View {
        Text(attributedText)
    }

    private var attributedText: AttributedString {
        var attributed = AttributedString(text)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return attributed }

        if let range = attributed.range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].backgroundColor = .yellow.opacity(0.35)
            attributed[range].foregroundColor = DesignTokens.ColorToken.primaryText
        }
        return attributed
    }
}

/// 搜索日期过滤选项。
enum DocumentSearchDateFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case last7Days
    case last30Days
    case custom

    var id: Self { self }

    var title: String {
        switch self {
        case .all:
            return "全部"
        case .last7Days:
            return "近 7 天"
        case .last30Days:
            return "近 30 天"
        case .custom:
            return "自定义"
        }
    }
}

/// 搜索条件值对象。
struct DocumentSearchCriteria: Equatable {
    var query: String
    var categoryID: String?
    var tagID: UUID?
    var dateFilter: DocumentSearchDateFilter
    var customStartDate: Date
    var customEndDate: Date

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 文档搜索匹配器。
///
/// 集中封装标题、OCR、标签、分类和日期的本地匹配规则，便于 UI 与性能测试复用同一套逻辑。
enum DocumentSearchMatcher {
    static func matches(
        _ document: ScanDocument,
        criteria: DocumentSearchCriteria,
        referenceDate: Date = Date()
    ) -> Bool {
        guard !document.isDeleted else { return false }
        guard matchesText(document, query: criteria.trimmedQuery) else { return false }
        guard matchesCategory(document, categoryID: criteria.categoryID) else { return false }
        guard matchesTag(document, tagID: criteria.tagID) else { return false }
        return matchesDate(document, criteria: criteria, referenceDate: referenceDate)
    }

    static func matchesTagText(_ document: ScanDocument, query: String) -> Bool {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return true }
        return document.tagNames.contains { $0.localizedStandardContains(trimmedQuery) }
    }

    private static func matchesText(_ document: ScanDocument, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return document.title.localizedStandardContains(query) ||
            document.ocrText.localizedStandardContains(query) ||
            matchesTagText(document, query: query)
    }

    private static func matchesCategory(_ document: ScanDocument, categoryID: String?) -> Bool {
        guard let categoryID else { return true }
        return document.categoryId == categoryID
    }

    private static func matchesTag(_ document: ScanDocument, tagID: UUID?) -> Bool {
        guard let tagID else { return true }
        return document.tags.contains { $0.id == tagID }
    }

    private static func matchesDate(
        _ document: ScanDocument,
        criteria: DocumentSearchCriteria,
        referenceDate: Date
    ) -> Bool {
        let documentDate = document.documentDate ?? document.createdAt
        let calendar = Calendar.current

        switch criteria.dateFilter {
        case .all:
            return true
        case .last7Days:
            let startDate = calendar.date(byAdding: .day, value: -7, to: referenceDate) ?? referenceDate
            return documentDate >= startDate
        case .last30Days:
            let startDate = calendar.date(byAdding: .day, value: -30, to: referenceDate) ?? referenceDate
            return documentDate >= startDate
        case .custom:
            let startDate = calendar.startOfDay(for: min(criteria.customStartDate, criteria.customEndDate))
            let endDate = calendar.date(
                byAdding: DateComponents(day: 1, second: -1),
                to: calendar.startOfDay(for: max(criteria.customStartDate, criteria.customEndDate))
            ) ?? max(criteria.customStartDate, criteria.customEndDate)
            return documentDate >= startDate && documentDate <= endDate
        }
    }
}

/// 搜索页分类目录。
private enum SearchCategoryCatalog {
    static let options: [SearchCategoryOption] = [
        SearchCategoryOption(id: "receipt", name: "收据/小票"),
        SearchCategoryOption(id: "invoice", name: "发票"),
        SearchCategoryOption(id: "contract", name: "合同/协议"),
        SearchCategoryOption(id: "certificate", name: "证件/证书"),
        SearchCategoryOption(id: "insurance", name: "保险/保单"),
        SearchCategoryOption(id: "tax", name: "税务/财务"),
        SearchCategoryOption(id: "bank", name: "银行/账单"),
        SearchCategoryOption(id: "medical", name: "医疗资料"),
        SearchCategoryOption(id: "education", name: "学习/证书"),
        SearchCategoryOption(id: "travel", name: "旅行/票据"),
        SearchCategoryOption(id: "home", name: "房屋/家庭"),
        SearchCategoryOption(id: "other", name: "其他")
    ]

    static func name(for categoryID: String) -> String {
        options.first { $0.id == categoryID }?.name ?? "其他"
    }
}

/// 搜索页分类项。
private struct SearchCategoryOption: Identifiable {
    let id: String
    let name: String
}

/// 从持久化字符串解码最近搜索列表。
private func getRecentSearches(from data: String) -> [String] {
    guard let jsonData = data.data(using: .utf8),
          let searches = try? JSONDecoder().decode([String].self, from: jsonData)
    else {
        return []
    }
    return searches
}

/// 编码最近搜索列表到 `AppStorage`。
private func encodeRecentSearches(_ searches: [String]) -> String {
    guard let data = try? JSONEncoder().encode(searches),
          let encoded = String(data: data, encoding: .utf8)
    else {
        return "[]"
    }
    return encoded
}