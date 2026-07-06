import AppKit
import SwiftUI

/// ウィンドウの閉じるボタン（×）を破棄確認ゲートへ接続する `NSWindowDelegate` プロキシ。
///
/// SwiftUI が管理するウィンドウの既存デリゲートを置き換えると内部のシーン管理が
/// 壊れるため、元のデリゲートを保持して `windowShouldClose` 以外の全メッセージを
/// 転送する。承諾時のクローズは `window.close()`（`performClose` と違い
/// `windowShouldClose` を再度呼ばない）で行い、確認ループを避ける。
@MainActor
final class WindowDiscardGate: NSObject, NSWindowDelegate {
    private weak var coordinator: AppCoordinator?
    private weak var original: NSWindowDelegate?

    init(coordinator: AppCoordinator, original: NSWindowDelegate?) {
        self.coordinator = coordinator
        self.original = original
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let coordinator else { return true }

        guard coordinator.requestWindowCloseConfirmation(
            onConfirmed: { [weak sender] in sender?.close() }
        ) else {
            return false
        }

        return original?.windowShouldClose?(sender) ?? true
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if original?.responds(to: aSelector) == true {
            return original
        }
        return super.forwardingTarget(for: aSelector)
    }
}

/// ビュー階層からホストウィンドウを取得し、`WindowDiscardGate` を差し込む。
struct WindowDiscardGateInstaller: NSViewRepresentable {
    let coordinator: AppCoordinator

    final class Coordinator {
        var gate: WindowDiscardGate?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            install(on: view.window, context: context)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            install(on: nsView.window, context: context)
        }
    }

    private func install(on window: NSWindow?, context: Context) {
        guard let window else { return }
        // すでに差し込み済みなら何もしない（updateNSView の再入や再アタッチ対策）。
        if window.delegate === context.coordinator.gate, context.coordinator.gate != nil {
            return
        }

        let gate = WindowDiscardGate(coordinator: coordinator, original: window.delegate)
        context.coordinator.gate = gate
        window.delegate = gate
    }
}
