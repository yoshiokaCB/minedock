import Foundation

/// 非同期データ取得の進行状態を統一表現するロード状態。
///
/// idle/loading/loaded/error の 4 状態でローディング（要件 2.5）と
/// エラー+再試行（要件 1.4, 3.4, 4.4）を ViewModel・View 間で共有する。
enum LoadState<Value> {
    case idle
    case loading
    case loaded(Value)
    case error(AppError)
}

extension LoadState {
    /// 初期状態かどうか。
    var isIdle: Bool {
        if case .idle = self { return true }
        return false
    }

    /// 取得中かどうか。
    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    /// 取得済みの値（未取得時は nil）。
    var value: Value? {
        if case let .loaded(value) = self { return value }
        return nil
    }

    /// 失敗時のエラー（成功・未取得時は nil）。
    var error: AppError? {
        if case let .error(error) = self { return error }
        return nil
    }
}

/// 保持する値が Equatable のときは LoadState も Equatable。
extension LoadState: Equatable where Value: Equatable {}
