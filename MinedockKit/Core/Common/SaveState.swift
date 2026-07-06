import Foundation

/// 書き込み操作の進行状態。
///
/// ドラフト本文は各セッションが別プロパティで保持する。失敗時は
/// `failed` にエラーだけを保持し、入力内容を破棄しない責務境界を保つ。
enum SaveState: Equatable {
    case idle
    case saving
    case failed(AppError)

    var isSaving: Bool {
        if case .saving = self { return true }
        return false
    }

    var error: AppError? {
        if case let .failed(error) = self { return error }
        return nil
    }

    /// 保存開始へ遷移する。すでに保存中なら再入を拒否する。
    @discardableResult
    mutating func beginSaving() -> Bool {
        guard !isSaving else { return false }
        self = .saving
        return true
    }

    mutating func finishSaving() {
        self = .idle
    }

    mutating func fail(_ error: AppError) {
        self = .failed(error)
    }
}
