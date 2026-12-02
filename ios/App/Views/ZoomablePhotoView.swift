import SwiftUI
import UIKit

/// A photo in a pinch-to-zoom, drag-to-pan scroll view. Taps are reported in
/// image pixels together with a fingertip-sized radius in image pixels.
/// Rings are drawn in image space inside the zoomable content, so they follow
/// the zoom.
struct ZoomablePhotoView: UIViewRepresentable {
    struct Ring: Equatable {
        var center: CGPoint   // image pixels
        var radius: Double    // image pixels
    }

    let image: UIImage
    let roundID: UUID
    let acceptsTaps: Bool
    let hintRing: Ring?
    let revealRing: Ring?
    /// Easy: a soft glow around the creature (no cost).
    var glowRing: Ring? = nil
    /// Easy: a wrong tap makes a gentle blue ripple instead of the red one.
    var gentleMiss = false
    /// (point in image pixels, fingertip radius in image pixels) -> true when the creature was found.
    let onTap: (CGPoint, Double) -> Bool

    final class FitScrollView: UIScrollView {
        var onLayout: (@MainActor () -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> FitScrollView {
        let scroll = FitScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.bouncesZoom = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = context.coordinator
        let coordinator = context.coordinator
        coordinator.attach(to: scroll)
        scroll.onLayout = { [weak coordinator, weak scroll] in
            if let coordinator = coordinator, let scroll = scroll {
                coordinator.layoutContent(in: scroll)
            }
        }
        return scroll
    }

    func updateUIView(_ uiView: FitScrollView, context: Context) {
        context.coordinator.update(image: image, roundID: roundID, acceptsTaps: acceptsTaps,
                                   hintRing: hintRing, revealRing: revealRing,
                                   glowRing: glowRing, gentleMiss: gentleMiss,
                                   onTap: onTap, scroll: uiView)
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        private let imageView = UIImageView()
        private let hintLayer = CAShapeLayer()
        private let revealLayer = CAShapeLayer()
        private let glowLayer = CAShapeLayer()
        private weak var scroll: UIScrollView?

        private var currentRound: UUID?
        private var pixelSize = CGSize.zero
        private var laidOutBounds = CGSize.zero
        private var fitSize = CGSize.zero
        private var acceptsTaps = false
        private var onTap: (CGPoint, Double) -> Bool = { _, _ in false }
        private var hintRing: Ring?
        private var revealRing: Ring?
        private var glowRing: Ring?
        private var gentleMiss = false

        func attach(to scroll: UIScrollView) {
            self.scroll = scroll
            imageView.contentMode = .scaleToFill
            imageView.isUserInteractionEnabled = true
            scroll.addSubview(imageView)

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            imageView.addGestureRecognizer(tap)

            for layer in [glowLayer, hintLayer, revealLayer] {
                layer.fillColor = nil
                layer.isHidden = true
                imageView.layer.addSublayer(layer)
            }
            hintLayer.strokeColor = UIColor(red: 232.0 / 255, green: 178.0 / 255, blue: 58.0 / 255, alpha: 1).cgColor
            revealLayer.strokeColor = UIColor.white.cgColor
            revealLayer.lineDashPattern = [10, 6]
            let gold = UIColor(red: 232.0 / 255, green: 178.0 / 255, blue: 58.0 / 255, alpha: 1)
            glowLayer.fillColor = gold.withAlphaComponent(0.22).cgColor
            glowLayer.strokeColor = nil
            glowLayer.shadowColor = gold.cgColor
            glowLayer.shadowOpacity = 0.9
            glowLayer.shadowOffset = .zero
        }

        func update(image: UIImage, roundID: UUID, acceptsTaps: Bool,
                    hintRing: Ring?, revealRing: Ring?, glowRing: Ring?, gentleMiss: Bool,
                    onTap: @escaping (CGPoint, Double) -> Bool, scroll: UIScrollView) {
            self.onTap = onTap
            self.acceptsTaps = acceptsTaps
            self.gentleMiss = gentleMiss
            if currentRound != roundID {
                currentRound = roundID
                imageView.image = image
                pixelSize = CGSize(width: image.size.width * image.scale,
                                   height: image.size.height * image.scale)
                scroll.zoomScale = 1
                laidOutBounds = .zero
                removeRipples()
                self.hintRing = nil
                self.revealRing = nil
                self.glowRing = nil
                applyRings()
                scroll.setNeedsLayout()
            }
            if self.hintRing != hintRing || self.revealRing != revealRing || self.glowRing != glowRing {
                let glowChanged = self.glowRing != glowRing
                self.hintRing = hintRing
                self.revealRing = revealRing
                self.glowRing = glowRing
                applyRings()
                if glowChanged && glowRing != nil { pulseGlow() }
            }
        }

        func layoutContent(in scroll: UIScrollView) {
            let bounds = scroll.bounds.size
            guard bounds.width > 0, bounds.height > 0, pixelSize.width > 0, pixelSize.height > 0 else { return }
            if bounds != laidOutBounds {
                laidOutBounds = bounds
                scroll.zoomScale = 1
                let s = min(bounds.width / pixelSize.width, bounds.height / pixelSize.height)
                fitSize = CGSize(width: pixelSize.width * s, height: pixelSize.height * s)
                imageView.frame = CGRect(origin: .zero, size: fitSize)
                scroll.contentSize = fitSize
                applyRings()
            }
            centre(in: scroll)
        }

        private func centre(in scroll: UIScrollView) {
            let bounds = scroll.bounds.size
            var frame = imageView.frame
            frame.origin.x = frame.width < bounds.width ? (bounds.width - frame.width) / 2 : 0
            frame.origin.y = frame.height < bounds.height ? (bounds.height - frame.height) / 2 : 0
            if frame != imageView.frame {
                imageView.frame = frame
            }
        }

        private func applyRings() {
            let scale: CGFloat = (fitSize.width > 0 && pixelSize.width > 0) ? fitSize.width / pixelSize.width : 0
            let zoom = max(scroll?.zoomScale ?? 1, 1)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            configure(glowLayer, ring: glowRing, scale: scale, zoom: zoom)
            glowLayer.lineWidth = 0
            glowLayer.shadowRadius = 14 / zoom
            configure(hintLayer, ring: hintRing, scale: scale, zoom: zoom)
            configure(revealLayer, ring: revealRing, scale: scale, zoom: zoom)
            CATransaction.commit()
        }

        private func configure(_ layer: CAShapeLayer, ring: Ring?, scale: CGFloat, zoom: CGFloat) {
            guard let ring = ring, scale > 0 else {
                layer.isHidden = true
                layer.path = nil
                return
            }
            let r = CGFloat(ring.radius) * scale
            let c = CGPoint(x: ring.center.x * scale, y: ring.center.y * scale)
            layer.path = UIBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).cgPath
            layer.lineWidth = 3.5 / zoom
            layer.isHidden = false
        }

        /// Fades the glow in and then lets it breathe slowly.
        private func pulseGlow() {
            glowLayer.removeAllAnimations()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = 1.2
            glowLayer.add(fade, forKey: "fadeIn")
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 1.0
            breathe.toValue = 0.55
            breathe.duration = 1.6
            breathe.beginTime = CACurrentMediaTime() + 1.2
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glowLayer.add(breathe, forKey: "breathe")
        }

        private func removeRipples() {
            let ripples = (imageView.layer.sublayers ?? []).filter { $0.name == "ripple" }
            for layer in ripples {
                layer.removeAllAnimations()
                layer.removeFromSuperlayer()
            }
        }

        private func ripple(at point: CGPoint) {
            let zoom = max(scroll?.zoomScale ?? 1, 1)
            let r = 10 / zoom
            // Easy: a calm blue rather than the red miss colour.
            let red = gentleMiss
                ? UIColor(red: 140.0 / 255, green: 190.0 / 255, blue: 1, alpha: 1)
                : UIColor(red: 1, green: 90.0 / 255, blue: 77.0 / 255, alpha: 1)
            let layer = CAShapeLayer()
            layer.name = "ripple"
            layer.path = UIBezierPath(ovalIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)).cgPath
            layer.position = point
            layer.fillColor = red.withAlphaComponent(0.25).cgColor
            layer.strokeColor = red.cgColor
            layer.lineWidth = 3 / zoom
            imageView.layer.addSublayer(layer)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock {
                layer.removeFromSuperlayer()
            }
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.4
            grow.toValue = 4.0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1.0
            fade.toValue = 0.0
            let group = CAAnimationGroup()
            group.animations = [grow, fade]
            group.duration = 0.5
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.opacity = 0
            layer.add(group, forKey: "ripple")
            CATransaction.commit()
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard acceptsTaps, let scroll = scroll, fitSize.width > 0, pixelSize.width > 0 else { return }
            let size = imageView.bounds.size
            guard size.width > 0, size.height > 0 else { return }
            let p = gesture.location(in: imageView)
            let pixel = CGPoint(x: p.x / size.width * pixelSize.width,
                                y: p.y / size.height * pixelSize.height)
            let pointsPerPixel = Double(fitSize.width / pixelSize.width)
            let minRadius = 22.0 / pointsPerPixel / Double(max(scroll.zoomScale, 1))
            let hit = onTap(pixel, minRadius)
            if !hit {
                ripple(at: p)
            }
        }

        // MARK: UIScrollViewDelegate

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centre(in: scrollView)
            applyRings()
        }
    }
}
