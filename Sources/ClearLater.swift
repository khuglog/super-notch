import Foundation

/// Hiện một dòng báo rồi tự xoá sau vài giây. Lần hiện mới huỷ lần xoá cũ;
/// đến hạn chỉ xoá nếu nội dung vẫn là dòng đã hiện (ai đó đổi rồi thì giữ nguyên).
@MainActor
final class ClearLater {
    private var work: DispatchWorkItem?
    private var clear: (() -> Void)?

    func show<Root: AnyObject, Value: Equatable>(
        _ value: Value,
        on root: Root,
        _ keyPath: ReferenceWritableKeyPath<Root, Value?>,
        for seconds: TimeInterval,
        then done: (() -> Void)? = nil
    ) {
        root[keyPath: keyPath] = value
        clear = { [weak root] in
            guard let root, root[keyPath: keyPath] == value else { return }
            root[keyPath: keyPath] = nil
            done?()
        }
        work?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                let c = self?.clear
                self?.clear = nil
                c?()
            }
        }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    func cancel() {
        work?.cancel()
        work = nil
        clear = nil
    }
}
