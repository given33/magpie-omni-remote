@testable import MagpieOmni
import SwiftUI
import UIKit

/// 1D 弹簧积分器，用于驱动液态玻璃溢出菜单的展开与收拢形态插值。
struct MagpieSpring1D: Sendable, Equatable {
    var value: CGFloat
    var velocity: CGFloat

    init(value: CGFloat = 0, velocity: CGFloat = 0) {
        self.value = value
        self.velocity = velocity
    }

    mutating func step(dt: CGFloat, target: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        let clampedDT = min(max(dt, 0), 1.0 / 30.0)
        guard clampedDT > 0 else { return }
        let displacement = value - target
        let acceleration = -stiffness * displacement - damping * velocity
        velocity += acceleration * clampedDT
        value += velocity * clampedDT
    }

    func isSettled(near target: CGFloat, epsilon: CGFloat = 0.002) -> Bool {
        abs(value - target) < epsilon && abs(velocity) < epsilon
    }
}

/// 液态玻璃溢出菜单中的单个选项描述。
struct LiquidOverflowItem: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case page(AppPage)
        case customize
    }

    let id: String
    let title: String
    let icon: String
    let tintColor: UIColor
    let isSelected: Bool
    let action: Action
}

/// 溢出菜单从原生底栏位置形变展开时的锚点信息。
struct LiquidOverflowAnchor: Equatable {
    let platterFrame: CGRect
    let moreSlotFrame: CGRect
    let bottomMargin: CGFloat
}

/// 溢出菜单目标尺寸与拖拽命中坐标计算器。
struct LiquidOverflowLayout {
    struct Metrics: Equatable {
        let frame: CGRect
        let rowHeight: CGFloat
        let contentHeight: CGFloat
        let scrollable: Bool
        let hasSeparatorBeforeLast: Bool
    }

    static let horizontalPadding: CGFloat = 8
    static let verticalPadding: CGFloat = 8
    static let separatorHeight: CGFloat = 9

    static func menuMetrics(
        for itemCount: Int,
        hasSeparatorBeforeLast: Bool,
        anchor: LiquidOverflowAnchor,
        containerBounds: CGRect,
        safeArea: UIEdgeInsets
    ) -> Metrics {
        guard itemCount > 0 else {
            return Metrics(
                frame: anchor.platterFrame,
                rowHeight: 44,
                contentHeight: verticalPadding * 2,
                scrollable: false,
                hasSeparatorBeforeLast: false
            )
        }

        let isShortHeight = containerBounds.height < 500
        let rowHeight: CGFloat = isShortHeight ? 38 : 44
        let sepHeight: CGFloat = hasSeparatorBeforeLast ? separatorHeight : 0
        let contentHeight = verticalPadding * 2 + CGFloat(itemCount) * rowHeight + sepHeight

        let maxAllowedWidth = max(180, containerBounds.width - safeArea.left - safeArea.right - 32)
        let targetWidth = min(maxAllowedWidth, max(anchor.platterFrame.width, 248))

        let minX = safeArea.left + 16
        let maxX = max(minX, containerBounds.width - safeArea.right - 16 - targetWidth)
        let targetX = min(max(anchor.platterFrame.midX - targetWidth / 2, minX), maxX)

        let availableHeightAbovePlatter = max(180, anchor.platterFrame.maxY - safeArea.top - 16)
        let targetHeight = min(contentHeight, availableHeightAbovePlatter)
        let targetY = anchor.platterFrame.maxY - targetHeight

        return Metrics(
            frame: CGRect(x: targetX, y: targetY, width: targetWidth, height: targetHeight),
            rowHeight: rowHeight,
            contentHeight: contentHeight,
            scrollable: contentHeight > availableHeightAbovePlatter + 0.5,
            hasSeparatorBeforeLast: hasSeparatorBeforeLast
        )
    }

    static func rowFrame(
        at index: Int,
        itemCount: Int,
        contentWidth: CGFloat,
        rowHeight: CGFloat,
        hasSeparatorBeforeLast: Bool
    ) -> CGRect {
        let sepOffset: CGFloat = (hasSeparatorBeforeLast && itemCount > 1 && index == itemCount - 1) ? separatorHeight : 0
        let y = verticalPadding + CGFloat(index) * rowHeight + sepOffset
        return CGRect(
            x: horizontalPadding,
            y: y,
            width: max(0, contentWidth - horizontalPadding * 2),
            height: rowHeight
        )
    }

    static func rowIndex(
        at pointInContent: CGPoint,
        itemCount: Int,
        rowHeight: CGFloat,
        hasSeparatorBeforeLast: Bool
    ) -> Int? {
        guard itemCount > 0 else { return nil }
        for idx in 0..<itemCount {
            let sepOffset: CGFloat = (hasSeparatorBeforeLast && itemCount > 1 && idx == itemCount - 1) ? separatorHeight : 0
            let minY = verticalPadding + CGFloat(idx) * rowHeight + sepOffset
            let maxY = minY + rowHeight
            if pointInContent.y >= minY && pointInContent.y <= maxY {
                return idx
            }
        }
        return nil
    }
}

/// 从原生 iOS 26/27 TabBar「更多」槽位液态形变展开的溢出菜单，支持点按与按住拖拽滑选。
@available(iOS 26.0, *)
@MainActor
final class LiquidTabOverflowMenu: UIView {
    private enum Phase {
        case hidden
        case opening
        case open
        case closing
    }

    private let dimmingView = UIView()
    private let glassPanel: UIVisualEffectView = {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        return UIVisualEffectView(effect: effect)
    }()
    private let scrollView = UIScrollView()
    private let contentHolder = UIView()
    private let highlightPill: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor.secondarySystemFill
        view.cornerConfiguration = .capsule()
        view.alpha = 0
        view.isUserInteractionEnabled = false
        return view
    }()
    private var separatorView: UIView?
    private var rowViews: [OverflowMenuRowView] = []

    private var items: [LiquidOverflowItem] = []
    private var anchor = LiquidOverflowAnchor(platterFrame: .zero, moreSlotFrame: .zero, bottomMargin: 0)
    private var layoutMetrics = LiquidOverflowLayout.Metrics(
        frame: .zero,
        rowHeight: 44,
        contentHeight: 0,
        scrollable: false,
        hasSeparatorBeforeLast: false
    )

    private var phase: Phase = .hidden
    private var morphSpring = MagpieSpring1D(value: 0, velocity: 0)
    private var displayLink: CADisplayLink?
    private var lastTickTimestamp: CFTimeInterval = 0

    private var isTrackingDrag = false
    private var hasLeftMoreSlot = false
    private var hoveredIndex: Int?

    var isActive: Bool {
        phase != .hidden
    }

    var onSelect: ((LiquidOverflowItem.Action) -> Void)?
    var onMorphStateChanged: ((Bool) -> Void)?
    var onDismissed: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        displayLink?.invalidate()
    }

    private func setupHierarchy() {
        isHidden = true
        isUserInteractionEnabled = false
        backgroundColor = .clear
        accessibilityViewIsModal = true

        dimmingView.backgroundColor = .black
        dimmingView.alpha = 0
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
        dimmingView.addGestureRecognizer(dismissTap)
        addSubview(dimmingView)

        glassPanel.clipsToBounds = true
        glassPanel.alpha = 0
        addSubview(glassPanel)

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = false
        scrollView.backgroundColor = .clear
        glassPanel.contentView.addSubview(scrollView)

        contentHolder.backgroundColor = .clear
        scrollView.addSubview(contentHolder)
        contentHolder.addSubview(highlightPill)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dimmingView.frame = bounds
        if phase == .open {
            layoutMetrics = LiquidOverflowLayout.menuMetrics(
                for: items.count,
                hasSeparatorBeforeLast: hasSeparatorBeforeCustomize,
                anchor: anchor,
                containerBounds: bounds,
                safeArea: safeAreaInsets
            )
            applyMorphProgress(1.0)
        }
    }

    private var hasSeparatorBeforeCustomize: Bool {
        items.count > 1 && items.last?.action == .customize
    }

    // MARK: - 展开与收拢控制

    func present(
        items: [LiquidOverflowItem],
        anchor: LiquidOverflowAnchor,
        tracking: Bool,
        initialPoint: CGPoint?
    ) {
        self.items = items
        self.anchor = anchor
        self.isTrackingDrag = tracking
        self.hasLeftMoreSlot = false
        self.hoveredIndex = nil

        layoutMetrics = LiquidOverflowLayout.menuMetrics(
            for: items.count,
            hasSeparatorBeforeLast: hasSeparatorBeforeCustomize,
            anchor: anchor,
            containerBounds: bounds,
            safeArea: safeAreaInsets
        )

        rebuildRows()
        scrollView.isScrollEnabled = layoutMetrics.scrollable
        if layoutMetrics.scrollable {
            let maxOffset = max(0, layoutMetrics.contentHeight - layoutMetrics.frame.height)
            scrollView.contentOffset = CGPoint(x: 0, y: maxOffset)
        } else {
            scrollView.contentOffset = .zero
        }

        let initialSelectedIdx = tracking ? nil : items.firstIndex(where: \.isSelected)
        setHoveredIndex(initialSelectedIdx, animated: false)

        isHidden = false
        isUserInteractionEnabled = true
        phase = .opening
        if morphSpring.value <= 0.01 {
            morphSpring = MagpieSpring1D(value: 0, velocity: 2.8)
        }

        onMorphStateChanged?(true)
        applyMorphProgress(morphSpring.value)
        startDisplayLink()

        if tracking, let initialPoint {
            updateDrag(at: initialPoint)
        }
    }

    func dismiss(animated: Bool = true) {
        guard phase != .hidden && phase != .closing else { return }
        isTrackingDrag = false

        if !animated || UIAccessibility.isReduceMotionEnabled {
            finishClosing()
            return
        }

        phase = .closing
        startDisplayLink()
    }

    // MARK: - 连续拖拽滑选（按目标几何命中，避免动画期漏选）

    func updateDrag(at pointInSelf: CGPoint) {
        guard isActive else { return }
        if !anchor.moreSlotFrame.insetBy(dx: -8, dy: -8).contains(pointInSelf) {
            hasLeftMoreSlot = true
        }

        let targetFrame = layoutMetrics.frame
        let insideX = pointInSelf.x >= targetFrame.minX - 24 && pointInSelf.x <= targetFrame.maxX + 24
        let insideY = pointInSelf.y >= targetFrame.minY - 12 && pointInSelf.y <= targetFrame.maxY + 12

        guard insideX && insideY else {
            setHoveredIndex(nil, animated: true)
            return
        }

        if layoutMetrics.scrollable {
            nudgeScrollIfNeeded(for: pointInSelf, targetFrame: targetFrame)
        }

        let pointInContent = CGPoint(
            x: pointInSelf.x - targetFrame.minX,
            y: pointInSelf.y - targetFrame.minY + scrollView.contentOffset.y
        )
        let hitIndex = LiquidOverflowLayout.rowIndex(
            at: pointInContent,
            itemCount: items.count,
            rowHeight: layoutMetrics.rowHeight,
            hasSeparatorBeforeLast: layoutMetrics.hasSeparatorBeforeLast
        )

        if hitIndex != hoveredIndex {
            if hitIndex != nil {
                MagpieHaptics.selection()
            }
            setHoveredIndex(hitIndex, animated: true)
        }
    }

    func endDrag(at pointInSelf: CGPoint) {
        guard isActive else { return }
        updateDrag(at: pointInSelf)
        isTrackingDrag = false

        if let idx = hoveredIndex, items.indices.contains(idx) {
            let item = items[idx]
            MagpieHaptics.light()
            dismiss()
            onSelect?(item.action)
            return
        }

        // 若手指仅在「更多」槽位短按停留后直接抬起、未移出至菜单行，保持打开便于点选。
        if !hasLeftMoreSlot {
            let restingIdx = items.firstIndex(where: \.isSelected)
            setHoveredIndex(restingIdx, animated: true)
            return
        }

        dismiss()
    }

    func cancelDrag() {
        guard isActive else { return }
        isTrackingDrag = false
        dismiss()
    }

    // MARK: - 行视图与布局

    private func rebuildRows() {
        rowViews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()
        separatorView?.removeFromSuperview()
        separatorView = nil

        let contentWidth = layoutMetrics.frame.width
        scrollView.contentSize = CGSize(width: contentWidth, height: layoutMetrics.contentHeight)
        contentHolder.frame = CGRect(x: 0, y: 0, width: contentWidth, height: layoutMetrics.contentHeight)

        for (index, item) in items.enumerated() {
            let frame = LiquidOverflowLayout.rowFrame(
                at: index,
                itemCount: items.count,
                contentWidth: contentWidth,
                rowHeight: layoutMetrics.rowHeight,
                hasSeparatorBeforeLast: layoutMetrics.hasSeparatorBeforeLast
            )

            if layoutMetrics.hasSeparatorBeforeLast, index == items.count - 1 {
                let sep = UIView()
                sep.backgroundColor = UIColor.separator.withAlphaComponent(0.28)
                sep.frame = CGRect(x: 16, y: frame.minY - 5, width: max(0, contentWidth - 32), height: 0.5)
                contentHolder.addSubview(sep)
                separatorView = sep
            }

            let row = OverflowMenuRowView(item: item)
            row.frame = frame
            row.onTap = { [weak self] tappedItem in
                guard let self, !self.isTrackingDrag else { return }
                MagpieHaptics.light()
                self.dismiss()
                self.onSelect?(tappedItem.action)
            }
            contentHolder.addSubview(row)
            rowViews.append(row)
        }
        contentHolder.sendSubviewToBack(highlightPill)
    }

    private func setHoveredIndex(_ index: Int?, animated: Bool) {
        hoveredIndex = index
        for (idx, row) in rowViews.enumerated() {
            row.setHighlighted(idx == index)
        }

        let targetFrame: CGRect? = index.map {
            LiquidOverflowLayout.rowFrame(
                at: $0,
                itemCount: items.count,
                contentWidth: layoutMetrics.frame.width,
                rowHeight: layoutMetrics.rowHeight,
                hasSeparatorBeforeLast: layoutMetrics.hasSeparatorBeforeLast
            )
        }
        let targetColor: UIColor = {
            if let index, items.indices.contains(index) {
                return items[index].tintColor.withAlphaComponent(0.16)
            }
            return UIColor.secondarySystemFill
        }()

        let updates = {
            if let targetFrame {
                self.highlightPill.frame = targetFrame
                self.highlightPill.backgroundColor = targetColor
                self.highlightPill.alpha = 1
            } else {
                self.highlightPill.alpha = 0
            }
        }

        if animated {
            if let targetFrame, highlightPill.alpha == 0 {
                highlightPill.frame = targetFrame
            }
            UIView.animate(
                withDuration: 0.16,
                delay: 0,
                usingSpringWithDamping: 0.84,
                initialSpringVelocity: 0.45,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: updates
            )
        } else {
            updates()
        }
    }

    private func nudgeScrollIfNeeded(for pointInSelf: CGPoint, targetFrame: CGRect) {
        let edgeZone: CGFloat = 36
        let step: CGFloat = 8
        let maxOffset = max(0, layoutMetrics.contentHeight - targetFrame.height)
        guard maxOffset > 0 else { return }

        var offset = scrollView.contentOffset
        if pointInSelf.y < targetFrame.minY + edgeZone {
            offset.y = max(0, offset.y - step)
        } else if pointInSelf.y > targetFrame.maxY - edgeZone {
            offset.y = min(maxOffset, offset.y + step)
        }
        scrollView.contentOffset = offset
    }

    // MARK: - 120Hz 形态插值动画

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        lastTickTimestamp = CACurrentMediaTime()
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func stepAnimation(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTickTimestamp > 0 ? CGFloat(now - lastTickTimestamp) : (1.0 / 60.0)
        lastTickTimestamp = now

        let target: CGFloat = (phase == .closing) ? 0 : 1
        let stiffness: CGFloat = (phase == .closing) ? 420 : 340
        let damping: CGFloat = (phase == .closing) ? 38 : 24

        morphSpring.step(dt: dt, target: target, stiffness: stiffness, damping: damping)
        applyMorphProgress(morphSpring.value)

        if morphSpring.isSettled(near: target) {
            morphSpring = MagpieSpring1D(value: target, velocity: 0)
            applyMorphProgress(target)
            stopDisplayLink()

            if phase == .closing {
                finishClosing()
            } else {
                phase = .open
            }
        }
    }

    private func applyMorphProgress(_ rawT: CGFloat) {
        let t = min(max(rawT, 0), 1.08)
        let clamped = min(max(rawT, 0), 1)
        let start = anchor.platterFrame
        let end = layoutMetrics.frame

        let squeezeFactor: CGFloat
        if UIAccessibility.isReduceMotionEnabled {
            squeezeFactor = 1
        } else {
            let midWave = sin(.pi * clamped)
            squeezeFactor = 1.0 - 0.065 * midWave
        }

        let baseWidth = lerp(start.width, end.width, t)
        let width = max(44, baseWidth * squeezeFactor)
        let height = max(start.height, lerp(start.height, end.height, t))
        let midX = lerp(start.midX, end.midX, t)
        let maxY = lerp(start.maxY, end.maxY, t)

        glassPanel.frame = CGRect(x: midX - width / 2, y: maxY - height, width: width, height: height)

        // 底边锚定揭示：展开瞬间离拇指最近的底部菜单行率先完整露面，避免从顶部裁切。
        if layoutMetrics.scrollable {
            scrollView.frame = glassPanel.bounds
        } else {
            let contentWidth = max(glassPanel.bounds.width, end.width)
            scrollView.frame = CGRect(
                x: (glassPanel.bounds.width - contentWidth) / 2,
                y: glassPanel.bounds.height - end.height,
                width: contentWidth,
                height: end.height
            )
        }

        let startRadius = start.height / 2
        let endRadius: CGFloat = 26
        let currentRadius = max(12, lerp(startRadius, endRadius, clamped))
        glassPanel.cornerConfiguration = .uniformCorners(radius: .fixed(currentRadius))

        let dark = traitCollection.userInterfaceStyle == .dark
        dimmingView.alpha = clamped * (dark ? 0.30 : 0.11)
        glassPanel.alpha = phase == .closing ? min(1, clamped * 1.4) : 1

        let totalRows = max(1, rowViews.count)
        for (idx, row) in rowViews.enumerated() {
            let reverseIndex = CGFloat(totalRows - 1 - idx)
            let staggerStart = min(0.45, reverseIndex * 0.04)
            let localProgress = min(max((clamped - staggerStart) / max(0.35, 1 - staggerStart), 0), 1)
            row.alpha = localProgress
            let rise = UIAccessibility.isReduceMotionEnabled ? 0 : (1 - localProgress) * 9
            row.setRevealTranslationY(rise)
        }

        if hoveredIndex != nil {
            highlightPill.alpha = isTrackingDrag ? max(0.45, clamped) : clamped
        } else {
            highlightPill.alpha = 0
        }
    }

    private func finishClosing() {
        stopDisplayLink()
        phase = .hidden
        morphSpring = MagpieSpring1D(value: 0, velocity: 0)
        hoveredIndex = nil
        dimmingView.alpha = 0
        glassPanel.alpha = 0
        isHidden = true
        isUserInteractionEnabled = false
        onMorphStateChanged?(false)
        onDismissed?()
    }

    @objc private func handleBackdropTap() {
        dismiss()
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }
}

// MARK: - 辅助组件

@available(iOS 26.0, *)
@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: LiquidTabOverflowMenu?

    init(_ owner: LiquidTabOverflowMenu) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        owner?.stepAnimation(link)
    }
}

@available(iOS 26.0, *)
@MainActor
private final class OverflowMenuRowView: UIView {
    let item: LiquidOverflowItem
    var onTap: ((LiquidOverflowItem) -> Void)?

    private let badgeView = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let checkView = UIImageView()

    private var isHighlightedRow = false
    private var revealTranslationY: CGFloat = 0

    init(item: LiquidOverflowItem) {
        self.item = item
        super.init(frame: .zero)
        setup(item: item)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup(item: LiquidOverflowItem) {
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = item.title
        accessibilityTraits = item.isSelected ? [.button, .selected] : [.button]

        badgeView.backgroundColor = item.tintColor.withAlphaComponent(0.15)
        badgeView.layer.cornerRadius = 14
        badgeView.layer.cornerCurve = .continuous
        badgeView.isUserInteractionEnabled = false
        addSubview(badgeView)

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        iconView.image = UIImage(systemName: item.icon, withConfiguration: symbolConfig)
        iconView.tintColor = item.tintColor
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        badgeView.addSubview(iconView)

        titleLabel.text = item.title
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: item.isSelected ? .semibold : .medium)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        let checkConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        checkView.image = UIImage(systemName: "checkmark", withConfiguration: checkConfig)
        checkView.tintColor = item.tintColor
        checkView.isHidden = !item.isSelected
        addSubview(checkView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let midY = bounds.height / 2
        badgeView.frame = CGRect(x: 10, y: midY - 14, width: 28, height: 28)
        iconView.frame = badgeView.bounds.insetBy(dx: 5, dy: 5)
        let checkWidth: CGFloat = checkView.isHidden ? 0 : 20
        checkView.frame = CGRect(x: bounds.width - 12 - 16, y: midY - 8, width: 16, height: 16)
        let titleX = badgeView.frame.maxX + 10
        let titleMaxX = bounds.width - 12 - checkWidth - (checkWidth > 0 ? 6 : 0)
        titleLabel.frame = CGRect(x: titleX, y: 0, width: max(0, titleMaxX - titleX), height: bounds.height)
    }

    func setHighlighted(_ highlighted: Bool) {
        isHighlightedRow = highlighted
        titleLabel.font = UIFont.systemFont(
            ofSize: 15,
            weight: (highlighted || item.isSelected) ? .semibold : .medium
        )
        applyCombinedTransform()
    }

    func setRevealTranslationY(_ translationY: CGFloat) {
        revealTranslationY = translationY
        applyCombinedTransform()
    }

    private func applyCombinedTransform() {
        let scale: CGFloat = (isHighlightedRow && !UIAccessibility.isReduceMotionEnabled) ? 1.015 : 1.0
        transform = CGAffineTransform(translationX: 0, y: revealTranslationY).scaledBy(x: scale, y: scale)
    }

    @objc private func handleTap() {
        onTap?(item)
    }
}
