import Foundation
import SwiftUI

enum SearchCriterionID: String, CaseIterable, Identifiable, Hashable {
    case keywords
    case project
    case status
    case assignee
    case createdRange
    case updatedRange

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keywords: return "キーワード"
        case .project: return "プロジェクト"
        case .status: return "ステータス"
        case .assignee: return "担当者"
        case .createdRange: return "作成日"
        case .updatedRange: return "更新日"
        }
    }
}

struct SearchCriteriaChipState: Identifiable, Equatable {
    let id: SearchCriterionID
    let text: String
}

/// 検索条件の ID を Chip 表示名へ変換するための参照情報。
struct SearchCriteriaDisplayNames: Equatable {
    let projects: [Int: String]
    let statuses: [Int: String]
    let assignees: [Int: String]

    init(
        projects: [Int: String] = [:],
        statuses: [Int: String] = [:],
        assignees: [Int: String] = [:]
    ) {
        self.projects = projects
        self.statuses = statuses
        self.assignees = assignees
    }

    init(projects: [Project], filterMetadata: IssueFilterMetadata) {
        self.projects = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.name) })
        statuses = Dictionary(
            uniqueKeysWithValues: filterMetadata.statuses.map { ($0.id, $0.name) }
        )
        assignees = Dictionary(
            uniqueKeysWithValues: filterMetadata.assignees.map { ($0.id, $0.name) }
        )
    }
}

struct SearchCriteriaEditorState: Equatable {
    let chips: [SearchCriteriaChipState]

    init(criteria: IssueSearchCriteria, displayNames: SearchCriteriaDisplayNames) {
        var chips: [SearchCriteriaChipState] = []
        if !criteria.keywords.isEmpty {
            chips.append(.init(id: .keywords, text: "キーワード: \(criteria.keywords.joined(separator: " "))"))
        }
        if let projectId = criteria.projectId {
            let project = displayNames.projects[projectId] ?? "#\(projectId)"
            chips.append(.init(id: .project, text: "プロジェクト: \(project)"))
        }
        if criteria.statusScope != .any {
            chips.append(.init(
                id: .status,
                text: "ステータス: \(Self.statusText(criteria.statusScope, names: displayNames.statuses))"
            ))
        }
        if let assignee = criteria.assignee {
            chips.append(.init(
                id: .assignee,
                text: "担当者: \(Self.assigneeText(assignee, names: displayNames.assignees))"
            ))
        }
        if let range = criteria.createdRange, range.from != nil || range.to != nil {
            chips.append(.init(id: .createdRange, text: "作成日: \(Self.rangeText(range))"))
        }
        if let range = criteria.updatedRange, range.from != nil || range.to != nil {
            chips.append(.init(id: .updatedRange, text: "更新日: \(Self.rangeText(range))"))
        }
        self.chips = chips
    }

    func removing(_ id: SearchCriterionID, from criteria: IssueSearchCriteria) -> IssueSearchCriteria {
        var updated = criteria
        switch id {
        case .keywords: updated.keywords = []
        case .project: updated.projectId = nil
        case .status: updated.statusScope = .any
        case .assignee: updated.assignee = nil
        case .createdRange: updated.createdRange = nil
        case .updatedRange: updated.updatedRange = nil
        }
        return updated
    }

    func editing(
        _ id: SearchCriterionID,
        value: String,
        in criteria: IssueSearchCriteria
    ) -> IssueSearchCriteria? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return removing(id, from: criteria) }
        var updated = criteria
        switch id {
        case .keywords:
            updated.keywords = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        case .project:
            guard let id = Self.integer(from: trimmed) else { return nil }
            updated.projectId = id
        case .status:
            switch trimmed.lowercased() {
            case "any": updated.statusScope = .any
            case "open": updated.statusScope = .open
            case "closed": updated.statusScope = .closed
            default:
                guard let id = Self.integer(from: trimmed) else { return nil }
                updated.statusScope = .specific(id: id)
            }
        case .assignee:
            if trimmed.lowercased() == "me" {
                updated.assignee = .me
            } else {
                guard let id = Self.integer(from: trimmed) else { return nil }
                updated.assignee = .user(id: id)
            }
        case .createdRange:
            guard let range = Self.range(from: trimmed) else { return nil }
            updated.createdRange = range
        case .updatedRange:
            guard let range = Self.range(from: trimmed) else { return nil }
            updated.updatedRange = range
        }
        return updated
    }

    func editorValue(for id: SearchCriterionID, criteria: IssueSearchCriteria) -> String {
        switch id {
        case .keywords: return criteria.keywords.joined(separator: " ")
        case .project: return criteria.projectId.map(String.init) ?? ""
        case .status: return Self.statusEditorText(criteria.statusScope)
        case .assignee:
            guard let assignee = criteria.assignee else { return "" }
            return Self.assigneeEditorText(assignee)
        case .createdRange: return criteria.createdRange.map(Self.rangeEditorText) ?? ""
        case .updatedRange: return criteria.updatedRange.map(Self.rangeEditorText) ?? ""
        }
    }

    var availableToAdd: [SearchCriterionID] {
        let existing = Set(chips.map(\.id))
        return SearchCriterionID.allCases.filter { !existing.contains($0) }
    }

    private static func statusText(_ status: StatusScope, names: [Int: String]) -> String {
        switch status {
        case .any: return "すべて"
        case .open: return "未完了"
        case .closed: return "完了"
        case .specific(let id): return names[id] ?? "#\(id)"
        }
    }

    private static func statusEditorText(_ status: StatusScope) -> String {
        switch status {
        case .any: return "any"
        case .open: return "open"
        case .closed: return "closed"
        case .specific(let id): return String(id)
        }
    }

    private static func assigneeText(_ assignee: AssigneeScope, names: [Int: String]) -> String {
        switch assignee {
        case .me: return "自分"
        case .user(let id): return names[id] ?? "#\(id)"
        }
    }

    private static func assigneeEditorText(_ assignee: AssigneeScope) -> String {
        switch assignee {
        case .me: return "me"
        case .user(let id): return String(id)
        }
    }

    private static func rangeText(_ range: SearchDateRange) -> String {
        let from = range.from.map { dateFormatter.string(from: $0) } ?? "指定なし"
        let to = range.to.map { dateFormatter.string(from: $0) } ?? "指定なし"
        return "\(from) 〜 \(to)"
    }

    private static func rangeEditorText(_ range: SearchDateRange) -> String {
        let from = range.from.map { dateFormatter.string(from: $0) } ?? ""
        let to = range.to.map { dateFormatter.string(from: $0) } ?? ""
        return "\(from)...\(to)"
    }

    private static func integer(from value: String) -> Int? {
        Int(value.trimmingCharacters(in: CharacterSet(charactersIn: "#")))
    }

    private static func range(from value: String) -> SearchDateRange? {
        let parts = value.components(separatedBy: "...")
        guard parts.count == 2 else { return nil }
        let from = parts[0].isEmpty ? nil : dateFormatter.date(from: parts[0])
        let to = parts[1].isEmpty ? nil : dateFormatter.date(from: parts[1])
        guard (parts[0].isEmpty || from != nil), (parts[1].isEmpty || to != nil) else { return nil }
        return SearchDateRange(from: from, to: to)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()
}

/// 解釈済み条件を既存 Chip で示し、編集・削除のたびに再検索を要求する。
struct SearchCriteriaEditorView: View {
    let criteria: IssueSearchCriteria
    let displayNames: SearchCriteriaDisplayNames
    let onChange: (IssueSearchCriteria) -> Void

    @State private var editingCriterion: SearchCriterionID?
    @State private var editorText = ""

    var body: some View {
        let state = SearchCriteriaEditorState(criteria: criteria, displayNames: displayNames)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            Text("検索条件")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            ForEach(state.chips) { chip in
                HStack(spacing: DesignTokens.Spacing.sm) {
                    Button {
                        beginEditing(chip.id, state: state)
                    } label: {
                        ChipView(text: chip.text, systemImage: "slider.horizontal.3", tone: .accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("searchCriterionEdit-\(chip.id.rawValue)")

                    Button {
                        onChange(state.removing(chip.id, from: criteria))
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(chip.id.title)を削除")
                }
            }

            if !state.availableToAdd.isEmpty {
                Menu {
                    ForEach(state.availableToAdd) { criterion in
                        Button(criterion.title) {
                            beginEditing(criterion, state: state)
                        }
                    }
                } label: {
                    Label("条件を追加", systemImage: "plus")
                }
                .accessibilityIdentifier("searchCriterionAddMenu")
            }
        }
        .popover(isPresented: editorPresented) {
            criterionEditor(state: state)
        }
    }

    private var editorPresented: Binding<Bool> {
        Binding(
            get: { editingCriterion != nil },
            set: { if !$0 { editingCriterion = nil } }
        )
    }

    private func beginEditing(_ criterion: SearchCriterionID, state: SearchCriteriaEditorState) {
        editorText = state.editorValue(for: criterion, criteria: criteria)
        editingCriterion = criterion
    }

    private func criterionEditor(state: SearchCriteriaEditorState) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            if let criterion = editingCriterion {
                Text(criterion.title)
                    .font(DesignTokens.Typography.sectionHeader)
                TextField(editorPrompt(for: criterion), text: $editorText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: DesignTokens.Spacing.xxl * 12)
                HStack(spacing: DesignTokens.Spacing.md) {
                    Button("キャンセル", role: .cancel) {
                        editingCriterion = nil
                    }
                    Spacer(minLength: DesignTokens.Spacing.md)
                    Button("適用") {
                        guard let updated = state.editing(criterion, value: editorText, in: criteria) else {
                            return
                        }
                        editingCriterion = nil
                        onChange(updated)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(DesignTokens.Spacing.xl)
    }

    private func editorPrompt(for criterion: SearchCriterionID) -> String {
        switch criterion {
        case .keywords: return "空白区切りのキーワード"
        case .project: return "プロジェクト ID"
        case .status: return "any / open / closed / ステータス ID"
        case .assignee: return "me / ユーザー ID"
        case .createdRange, .updatedRange: return "yyyy-MM-dd...yyyy-MM-dd"
        }
    }
}
