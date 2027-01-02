import SwiftUI

/// The video of a `FilterSampler`.
public struct FilterSampleView: NSViewRepresentable {
    private let sampler: FilterSampler?
    private let shows: KeyPath<FilterSampler.Frame, CVPixelBuffer>

    public init(sampler: FilterSampler?, shows: KeyPath<FilterSampler.Frame, CVPixelBuffer>) {
        self.sampler = sampler
        self.shows = shows
    }

    public func makeNSView(context: Context) -> SampleCanvas { SampleCanvas(sampler: sampler, shows: shows) }
    public func updateNSView(_ view: SampleCanvas, context: Context) { view.shows = shows }
}

@MainActor
public final class SampleCanvas: NSView {
    private let sampler: FilterSampler?
    var shows: KeyPath<FilterSampler.Frame, CVPixelBuffer>
    private var refresh: CADisplayLink?

    init(sampler: FilterSampler?, shows: KeyPath<FilterSampler.Frame, CVPixelBuffer>) {
        self.sampler = sampler
        self.shows = shows
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh?.invalidate()
        refresh = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(update))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        refresh = link
    }

    @objc private func update() {
        // Keep the previous image until the next sample is drawn, to avoid flicker
        guard let frame = sampler?.latestFrame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = CVPixelBufferGetIOSurface(frame[keyPath: shows])?.takeUnretainedValue()
        CATransaction.commit()
    }
}
