import SwiftUI

/// Hears how far a page has been swiped away. iOS moves the page; this only lets the bar go along with it.
@MainActor
final class BackSwipe: NSObject {
    static let shared = BackSwipe()
    weak var navigator: Navigator?
    private weak var watched: AnyObject?
    private let pages = NSHashTable<UINavigationController>.weakObjects()
    /// Not while a window lies over the page, where you slide over other things.
    var allowed = true {
        didSet {
            for pages in pages.allObjects {
                pages.interactivePopGestureRecognizer?.isEnabled = allowed
                if #available(iOS 26, *) { pages.interactiveContentPopGestureRecognizer?.isEnabled = allowed }
            }
        }
    }

    func watch(_ controller: UINavigationController) {
        pages.add(controller)
        controller.interactivePopGestureRecognizer?.addTarget(self, action: #selector(swiped))
        if #available(iOS 26, *) { controller.interactiveContentPopGestureRecognizer?.addTarget(self, action: #selector(swiped)) }
    }

    @objc func swiped(_ finger: UIGestureRecognizer) {
        guard let navigator, let finger = finger as? UIPanGestureRecognizer, let view = finger.view, let pages = view.next as? UINavigationController else { return }
        // without one, no page is moving; the bar then simply changes once the page has gone
        guard case .page = navigator.barInFront, let moving = pages.transitionCoordinator else {
            if finger.state != .began, finger.state != .changed, navigator.bar.swipe != .leaving { navigator.bar.swipe = nil }
            return
        }
        if watched !== moving {
            watched = moving
            moving.notifyWhenInteractionChanges { [weak navigator] now in navigator?.bar.swipe = now.isCancelled ? nil : .leaving }
            _ = moving.animate(alongsideTransition: nil) { [weak self, weak navigator] end in
                self?.watched = nil
                if end.isCancelled {
                    navigator?.bar.swipe = nil
                    return
                }
                // the path says it too, now or in a moment, and that ends it (Navigator.paths); this is only in case it never does
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    if self?.watched == nil { navigator?.bar.swipe = nil }
                }
            }
        }
        if finger.state == .began || finger.state == .changed, navigator.bar.swipe != .leaving { navigator.bar.swipe = .dragging(clamp(finger.translation(in: view).x / view.bounds.width)) }
    }
}

/// Swiping back from the edge also works without Apple's bar at the top.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
        BackSwipe.shared.watch(self)
    }

    public func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}
