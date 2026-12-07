import SwiftUI
import UIKit

/// Shows one page with pinch-to-zoom, double-tap zoom, tap zones and swipes.
struct PageView: UIViewRepresentable {
    let image: UIImage?
    let pageIndex: Int
    let direction: FlipDirection
    let animate: Bool
    /// Horizontal tap position, 0 (left edge) … 1 (right edge).
    var onTap: (CGFloat) -> Void
    var onSwipe: (UISwipeGestureRecognizer.Direction) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ZoomScrollView {
        let coordinator = context.coordinator
        let view = ZoomScrollView()
        view.delegate = coordinator
        view.minimumZoomScale = 1
        view.maximumZoomScale = 5
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.backgroundColor = .black
        view.contentInsetAdjustmentBehavior = .never
        view.imageView.contentMode = .scaleAspectFit
        view.addSubview(view.imageView)

        let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.require(toFail: doubleTap)
        view.addGestureRecognizer(tap)

        for swipeDirection in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleSwipe(_:)))
            swipe.direction = swipeDirection
            swipe.delegate = coordinator
            view.addGestureRecognizer(swipe)
        }

        coordinator.scrollView = view
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard view.imageView.image !== image else { return }

        let isNewPage = coordinator.lastIndex != pageIndex
        if isNewPage && view.zoomScale != 1 {
            view.setZoomScale(1, animated: false)
        }
        if animate && isNewPage && view.imageView.image != nil && image != nil && direction != .none {
            let option: UIView.AnimationOptions = direction == .forward ? .transitionCurlUp : .transitionCurlDown
            UIView.transition(with: view, duration: 0.35, options: [option, .allowUserInteraction]) {
                view.imageView.image = image
            }
        } else {
            view.imageView.image = image
        }
        if image != nil {
            coordinator.lastIndex = pageIndex
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: PageView?
        weak var scrollView: ZoomScrollView?
        var lastIndex = -1

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? ZoomScrollView)?.imageView
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = scrollView else { return }
            let x = gesture.location(in: view).x - view.contentOffset.x
            parent?.onTap(x / max(view.bounds.width, 1))
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = scrollView else { return }
            if view.zoomScale > 1.01 {
                view.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: view.imageView)
                let scale: CGFloat = 2.5
                let width = view.bounds.width / scale
                let height = view.bounds.height / scale
                view.zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
            }
        }

        @objc func handleSwipe(_ gesture: UISwipeGestureRecognizer) {
            parent?.onSwipe(gesture.direction)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // Swipes flip pages only when not zoomed in (otherwise you're panning).
            (scrollView?.zoomScale ?? 1) <= 1.01
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

final class ZoomScrollView: UIScrollView {
    let imageView = UIImageView()

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale <= minimumZoomScale + 0.001 {
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
    }
}
