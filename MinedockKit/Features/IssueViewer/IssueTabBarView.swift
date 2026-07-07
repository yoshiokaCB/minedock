import Foundation
import SwiftUI

private enum TabMetrics {
    static let maxLabelWidth: CGFloat = 160
}

/// 開いているチケットタブのタブバー（要件 3.3）。
///
/// 表示専用。タブの選択/クローズを `IssueViewModel` へ委譲する。
struct IssueTabBarView: View {
    @ObservedObject var viewModel: IssueViewModel
    var onRequestCloseTab: ((IssueTab.ID) -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                ForEach(viewModel.openTabs) { tab in
                    IssueTabItemView(
                        tab: tab,
                        isActive: tab.id == viewModel.activeTabId,
                        onSelect: {
                            viewModel.activeTabId = tab.id
                        },
                        onClose: {
                            if let onRequestCloseTab {
                                onRequestCloseTab(tab.id)
                            } else {
                                viewModel.closeTab(tab.id)
                            }
                        }
                    )
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.sm)
        }
    }
}

private struct IssueTabItemView: View {
    @ObservedObject var tab: IssueTab
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            selectButton
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("closeTab-\(tab.id)")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                .fill(isActive ? DesignTokens.Colors.accentMuted : Color.clear)
        )
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous))
    }

    @ViewBuilder
    private var selectButton: some View {
        if let subject = displayedSubject {
            Button {
                onSelect()
            } label: {
                tabLabel
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("issueTab-\(tab.id)")
            .help(subject)
        } else {
            Button {
                onSelect()
            } label: {
                tabLabel
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("issueTab-\(tab.id)")
        }
    }

    private var tabLabel: some View {
        Text(tab.displayTitle)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: TabMetrics.maxLabelWidth, alignment: .leading)
    }

    private var displayedSubject: String? {
        guard let issue = tab.detailState.value else { return nil }
        guard !issue.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return issue.subject
    }
}
