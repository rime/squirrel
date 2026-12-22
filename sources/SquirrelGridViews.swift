//
//  SquirrelGridViews.swift
//  Squirrel
//

import AppKit

private final class FlippedClipView: NSView {
  override var isFlipped: Bool { true }
}

private final class SquirrelGridTransitionCellView: NSView {
  override var isFlipped: Bool { true }
  let attributedString: NSAttributedString
  let cellPaddingX: CGFloat

  init(frame: NSRect, attributedString: NSAttributedString, cellPaddingX: CGFloat) {
    self.attributedString = attributedString
    self.cellPaddingX = cellPaddingX
    super.init(frame: frame)
    self.wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    let textW = max(0, bounds.width - cellPaddingX * 2)
    let strSize = attributedString.size()
    let centeredY = max(0, (bounds.height - strSize.height) / 2)
    let drawRect = NSRect(x: cellPaddingX, y: centeredY, width: textW, height: strSize.height)
    attributedString.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
  }
}

private func makeGridMaskLayer() -> CALayer {
  let layer = CALayer()
  layer.backgroundColor = NSColor.black.cgColor
  layer.cornerCurve = .continuous
  return layer
}

final class SquirrelGridPillView: NSView {
  override var isFlipped: Bool { true }
  lazy var gridPillMaskLayer = makeGridMaskLayer()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    isHidden = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

final class SquirrelGridOverlayView: NSView {
  override var isFlipped: Bool { true }

  let drawsHighlightedText: Bool
  var gridLayout: SquirrelGridLayout?
  lazy var gridTextMaskLayer = makeGridMaskLayer()
  lazy var gridActiveTextMaskLayer = makeGridMaskLayer()
  private var hiddenTransitionGlobalIndices = Set<Int>()
  private var transitionClipView: FlippedClipView?
  private var transitionCleanupWorkItem: DispatchWorkItem?
  private var transitionGeneration: Int = 0

  init(frame frameRect: NSRect, drawsHighlightedText: Bool) {
    self.drawsHighlightedText = drawsHighlightedText
    super.init(frame: frameRect)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    isHidden = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func clearCellTransitions(redrawImmediately: Bool = false) {
    transitionGeneration &+= 1
    transitionCleanupWorkItem?.cancel()
    transitionCleanupWorkItem = nil
    let hadHidden = !hiddenTransitionGlobalIndices.isEmpty
    let hadClip = transitionClipView != nil
    guard hadHidden || hadClip else { return }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    hiddenTransitionGlobalIndices.removeAll()
    transitionClipView?.removeFromSuperview()
    transitionClipView = nil
    if hadHidden {
      needsDisplay = true
      if redrawImmediately {
        displayIfNeeded()
      }
    }
    CATransaction.commit()
  }

  func runCellTransitions(_ specs: [SquirrelGridCellTransitionSpec], clipRect: NSRect, cellPaddingX: CGFloat) {
    clearCellTransitions()
    guard !specs.isEmpty, !clipRect.isEmpty else { return }

    let clipView = FlippedClipView(frame: clipRect)
    clipView.wantsLayer = true
    clipView.layer?.masksToBounds = true
    addSubview(clipView)
    transitionClipView = clipView

    var hidden = Set<Int>()
    CATransaction.begin()
    CATransaction.setDisableActions(true)

    for spec in specs {
      hidden.insert(spec.cell.globalIndex)
      let cellFrame = spec.cell.frame.offsetBy(dx: -clipRect.minX, dy: -clipRect.minY)
      let cellView = SquirrelGridTransitionCellView(
        frame: cellFrame,
        attributedString: drawsHighlightedText ? spec.cell.highlightedAttributedString : spec.cell.attributedString,
        cellPaddingX: cellPaddingX
      )
      clipView.addSubview(cellView)
      cellView.displayIfNeeded()

      if let layer = cellView.layer {
        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0

        if abs(spec.fromDeltaX) > 0.5 {
          let slide = CASpringAnimation(keyPath: "transform.translation.x")
          slide.fromValue = spec.fromDeltaX
          slide.toValue = 0
          slide.stiffness = 480
          slide.damping = 36
          slide.mass = 0.85
          slide.duration = slide.settlingDuration
          layer.add(slide, forKey: "reflowSlideX")
        }

        if spec.fadeIn {
          let fade = CABasicAnimation(keyPath: "opacity")
          fade.fromValue = 0.0
          fade.toValue = 1.0
          fade.duration = 0.16
          fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
          layer.add(fade, forKey: "reflowFadeIn")
        }
      }
    }

    CATransaction.commit()

    hiddenTransitionGlobalIndices = hidden
    let gen = transitionGeneration
    let workItem = DispatchWorkItem { [weak self] in
      guard let self, self.transitionGeneration == gen else { return }
      self.clearCellTransitions(redrawImmediately: true)
    }
    transitionCleanupWorkItem = workItem
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: workItem)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let layout = gridLayout else { return }

    if !drawsHighlightedText {
      if let preeditAttr = layout.preeditAttributedString, !layout.preeditRect.isEmpty {
        preeditAttr.draw(with: layout.preeditRect, options: [.usesLineFragmentOrigin])
      }

      if !layout.rowDividerRects.isEmpty {
        let isDark = self.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let dividerColor = NSColor.separatorColor.withAlphaComponent(isDark ? 0.24 : 0.16)
        dividerColor.setFill()
        for rect in layout.rowDividerRects {
          rect.fill()
        }
      }
    }

    for row in layout.visibleRows {
      for cell in row.cells {
        if hiddenTransitionGlobalIndices.contains(cell.globalIndex) {
          continue
        }
        let attrStr = drawsHighlightedText ? cell.highlightedAttributedString : cell.attributedString
        let textRect = NSRect(
          x: cell.frame.minX + layout.cellPaddingX,
          y: cell.frame.minY,
          width: max(0, cell.frame.width - layout.cellPaddingX * 2),
          height: cell.frame.height
        )
        let strSize = attrStr.size()
        let centeredY = textRect.minY + max(0, (textRect.height - strSize.height) / 2)
        let drawRect = NSRect(x: textRect.minX, y: centeredY, width: textRect.width, height: strSize.height)
        attrStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      }
    }

    if !drawsHighlightedText, let trackRect = layout.scrollbarTrackRect, let thumbRect = layout.scrollbarThumbRect {
      let trackColor = NSColor.secondaryLabelColor.withAlphaComponent(0.12)
      trackColor.setFill()
      NSBezierPath(roundedRect: trackRect, xRadius: trackRect.width / 2, yRadius: trackRect.width / 2).fill()

      let thumbColor = NSColor.secondaryLabelColor.withAlphaComponent(0.45)
      thumbColor.setFill()
      NSBezierPath(roundedRect: thumbRect, xRadius: thumbRect.width / 2, yRadius: thumbRect.width / 2).fill()
    }
  }
}

// What the view last drew for the grid, used to decide which changes animate.
struct SquirrelGridAnimationState {
  var lastCompositionID: Int?
  var lastExpanded = false
  var lastViewportTopRow = 0
  var lastRow0Cells: [SquirrelGridCell] = []
}

extension SquirrelView {
  private static let gridOverlaySlideAnimationKey = "gridOverlaySlide"

  var isEffectiveAppearanceDark: Bool {
    self.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
  }

  func resetGridAnimationState() {
    gridAnimationState = SquirrelGridAnimationState()
    if gridLayers.root != nil {
      gridLayers.cardClip.removeAnimation(forKey: "position")
      gridLayers.cardClip.removeAnimation(forKey: "bounds")
      gridLayers.shadow.removeAnimation(forKey: "position")
      gridLayers.shadow.removeAnimation(forKey: "bounds")
    }
    clearOverlaySlideAnimations()
    clearResizeMasks()
    gridOverlayView.clearCellTransitions()
    gridHighlightOverlayView.clearCellTransitions()
  }

  // The classic candidate list takes over the view: tear the grid down.
  func leaveGridMode() {
    gridLayout = nil
    gridOverlayView.gridLayout = nil
    gridOverlayView.layer?.mask = nil
    gridActivePillView.layer?.mask = nil
    gridHighlightOverlayView.gridLayout = nil
    gridHighlightOverlayView.layer?.mask = nil
    clearOverlaySlideAnimations()
    gridLayers.root?.removeFromSuperlayer()
    gridLayers.root = nil
    gridAnimationState.lastCompositionID = nil
    textView.isHidden = false
    gridOverlayView.isHidden = true
    gridActivePillView.isHidden = true
    gridHighlightOverlayView.isHidden = true
  }

  func currentPresentationCardScreenRect(in windowFrame: NSRect) -> NSRect? {
    guard gridLayers.root != nil else { return nil }
    let hasActiveResize = gridLayers.cardClip.animation(forKey: "position") != nil
      || gridLayers.cardClip.animation(forKey: "bounds") != nil
    guard hasActiveResize, let presentation = gridLayers.cardClip.presentation() else {
      return nil
    }
    let presFrame = presentation.frame
    guard !presFrame.isEmpty else { return nil }
    return SquirrelGridTransitionGeometry.screenRect(fromFlipped: presFrame, in: windowFrame)
  }

  func finishGridResizeTransition(targetCardRect: NSRect) {
    let cornerRadius = currentTheme.resolvedGridCornerRadius
    gridLayers.root?.frame = self.bounds
    applyBoxRect(targetCardRect, from: nil, to: gridLayers.shadow, cornerRadius: cornerRadius, animated: false)
    applyBoxRect(targetCardRect, from: nil, to: gridLayers.cardClip, cornerRadius: cornerRadius, animated: false)
    clearOverlaySlideAnimations()
    clearResizeMasks()
  }

  func updateGridHover(globalIndex: Int?) {
    guard let layout = gridLayout, gridLayers.root != nil else { return }
    let hoverRect: NSRect? = globalIndex.flatMap { targetIndex in
      for row in layout.visibleRows {
        if let cell = row.cells.first(where: { $0.globalIndex == targetIndex }) {
          return cell.frame
        }
      }
      return nil
    }
    let shouldAnimate = currentTheme.gridAnimation && (gridAnimationState.lastCompositionID == layout.compositionID)
    self.effectiveAppearance.performAsCurrentDrawingAppearance {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      applyGridHoverLayer(hoverRect: hoverRect, activeCellRect: layout.activeCellRect, animated: shouldAnimate)
      CATransaction.commit()
    }
  }

  func drawGrid(_ layout: SquirrelGridLayout, resizeTransition: SquirrelGridResizeTransition = .none) {
    self.gridLayout = layout
    self.gridOverlayView.gridLayout = layout
    self.gridHighlightOverlayView.gridLayout = layout
    self.textView.isHidden = true
    self.gridOverlayView.isHidden = false
    self.gridOverlayView.clearCellTransitions(redrawImmediately: false)
    self.gridHighlightOverlayView.clearCellTransitions(redrawImmediately: false)
    updateGridLayers(layout, resizeTransition: resizeTransition)
    self.gridOverlayView.needsDisplay = true
    self.gridOverlayView.displayIfNeeded()
    if !self.gridHighlightOverlayView.isHidden {
      self.gridHighlightOverlayView.needsDisplay = true
      self.gridHighlightOverlayView.displayIfNeeded()
    }
  }

  func gridHitTest(at point: NSPoint) -> SquirrelGridHitResult {
    guard let layout = gridLayout else { return .none }
    return SquirrelGridLayoutEngine.hitTest(point: point, contentOrigin: gridContentOrigin, layout: layout)
  }
}

private extension SquirrelView {
  func ensureGridRootLayer() -> CALayer {
    let layers = gridLayers
    if let existing = layers.root {
      return existing
    }
    self.layer?.sublayers = nil
    let root = CALayer()
    for layer in [layers.shadow, layers.cardClip, layers.hover, layers.activeCell, layers.fallbackActiveCell, layers.activeRowBorder] {
      layer.cornerCurve = .continuous
    }
    layers.shadow.masksToBounds = false
    layers.shadow.shadowColor = NSColor.black.cgColor
    layers.shadow.shadowRadius = 10
    layers.shadow.shadowOffset = CGSize(width: 0, height: 3)
    layers.cardClip.masksToBounds = true
    layers.activeRowBorder.backgroundColor = nil
    layers.activeRowBorder.borderWidth = 1.5
    layers.chevron.fillColor = nil
    layers.chevron.lineCap = .round
    layers.chevron.lineJoin = .round
    layers.chevron.lineWidth = 1.4

    for sub in [layers.preeditBg, layers.preeditHighlight, layers.activeRowBorder, layers.hover, layers.fallbackActiveCell, layers.divider, layers.chevron] {
      layers.cardClip.addSublayer(sub)
    }
    root.addSublayer(layers.shadow)
    root.addSublayer(layers.cardClip)
    self.layer?.addSublayer(root)
    layers.root = root
    return root
  }

  // swiftlint:disable:next function_parameter_count
  func makeSpringAnimation(
    keyPath: String,
    from fromValue: Any,
    to toValue: Any,
    stiffness: CGFloat,
    damping: CGFloat,
    isAdditive: Bool = false
  ) -> CASpringAnimation {
    let spring = CASpringAnimation(keyPath: keyPath)
    spring.isAdditive = isAdditive
    spring.fromValue = fromValue
    spring.toValue = toValue
    spring.stiffness = stiffness
    spring.damping = damping
    spring.mass = 0.85
    spring.duration = spring.settlingDuration
    return spring
  }

  func makeResizeAnimation(
    keyPath: String,
    from fromValue: Any,
    to toValue: Any,
    useEaseOut: Bool,
    isAdditive: Bool = false
  ) -> CABasicAnimation {
    if useEaseOut {
      let anim = CABasicAnimation(keyPath: keyPath)
      anim.isAdditive = isAdditive
      anim.fromValue = fromValue
      anim.toValue = toValue
      anim.duration = 0.22
      anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
      return anim
    }
    return makeSpringAnimation(keyPath: keyPath, from: fromValue, to: toValue, stiffness: 420, damping: 32, isAdditive: isAdditive)
  }

  // swiftlint:disable:next function_parameter_count
  func applyBoxRect(
    _ targetRect: NSRect,
    from fromRect: NSRect?,
    to layer: CALayer,
    cornerRadius: CGFloat,
    animated: Bool,
    useEaseOut: Bool = false
  ) {
    let targetBounds = NSRect(origin: .zero, size: targetRect.size)
    let targetPos = NSPoint(x: targetRect.midX, y: targetRect.midY)
    layer.cornerRadius = cornerRadius
    layer.cornerCurve = .continuous
    layer.bounds = targetBounds
    layer.position = targetPos

    if animated, let fromRect, (fromRect.size != targetRect.size || fromRect.origin != targetRect.origin) {
      let fromBounds = NSRect(origin: .zero, size: fromRect.size)
      let fromPos = NSPoint(x: fromRect.midX, y: fromRect.midY)
      layer.add(makeResizeAnimation(keyPath: "position", from: NSValue(point: fromPos), to: NSValue(point: targetPos), useEaseOut: useEaseOut), forKey: "position")
      layer.add(makeResizeAnimation(keyPath: "bounds", from: NSValue(rect: fromBounds), to: NSValue(rect: targetBounds), useEaseOut: useEaseOut), forKey: "bounds")
    } else {
      layer.removeAnimation(forKey: "position")
      layer.removeAnimation(forKey: "bounds")
    }
  }

  func applyAnimatedRect(_ rect: NSRect, to layer: CALayer, cornerRadius: CGFloat, animated: Bool) {
    let fromBounds = layer.presentation()?.bounds ?? layer.bounds
    let fromPos = layer.presentation()?.position ?? layer.position
    let targetBounds = NSRect(origin: .zero, size: rect.size)
    let targetPos = NSPoint(x: rect.midX, y: rect.midY)

    layer.cornerRadius = cornerRadius
    layer.bounds = targetBounds
    layer.position = targetPos

    if animated && !fromBounds.isEmpty && (fromBounds.size != targetBounds.size || fromPos != targetPos) {
      layer.add(makeSpringAnimation(keyPath: "position", from: NSValue(point: fromPos), to: NSValue(point: targetPos), stiffness: 560, damping: 38), forKey: "position")
      layer.add(makeSpringAnimation(keyPath: "bounds", from: NSValue(rect: fromBounds), to: NSValue(rect: targetBounds), stiffness: 560, damping: 38), forKey: "bounds")
    } else {
      layer.removeAnimation(forKey: "position")
      layer.removeAnimation(forKey: "bounds")
    }
  }

  func applyOpacity(_ target: Float, to layer: CALayer, animated: Bool, duration: CFTimeInterval = 0.12) {
    let fromOpacity = layer.presentation()?.opacity ?? layer.opacity
    layer.opacity = target
    if animated && abs(fromOpacity - target) > 0.01 {
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = fromOpacity
      fade.toValue = target
      fade.duration = duration
      fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
      layer.add(fade, forKey: "opacity")
    } else {
      layer.removeAnimation(forKey: "opacity")
    }
  }

  func clearOverlaySlideAnimations() {
    for overlayView in [gridOverlayView, gridActivePillView, gridHighlightOverlayView] as [NSView] {
      overlayView.layer?.removeAnimation(forKey: Self.gridOverlaySlideAnimationKey)
    }
  }

  func clearResizeMasks() {
    for (hostView, maskLayer) in [(gridOverlayView as NSView, gridOverlayView.gridTextMaskLayer), (gridActivePillView as NSView, gridActivePillView.gridPillMaskLayer)] {
      maskLayer.removeAnimation(forKey: "position")
      maskLayer.removeAnimation(forKey: "bounds")
      hostView.layer?.mask = nil
    }
  }

  func applyOverlaySlideAnimation(fromOffset: NSPoint, useEaseOut: Bool) {
    guard abs(fromOffset.x) > 0.5 || abs(fromOffset.y) > 0.5 else {
      clearOverlaySlideAnimations()
      return
    }
    for overlayView in [gridOverlayView, gridActivePillView, gridHighlightOverlayView] as [NSView] {
      guard let layer = overlayView.layer else { continue }
      let anim = makeResizeAnimation(keyPath: "position", from: NSValue(point: fromOffset), to: NSValue(point: .zero), useEaseOut: useEaseOut, isAdditive: true)
      layer.add(anim, forKey: Self.gridOverlaySlideAnimationKey)
    }
  }

  func updateGridLayers(_ layout: SquirrelGridLayout, resizeTransition: SquirrelGridResizeTransition) {
    let theme = currentTheme
    let targetCardRect = NSRect(origin: gridContentOrigin, size: layout.panelSize)
    let shouldAnimate = theme.gridAnimation && (gridAnimationState.lastCompositionID == layout.compositionID)
    let expandChanged = layout.isExpanded != gridAnimationState.lastExpanded

    self.effectiveAppearance.performAsCurrentDrawingAppearance {
      CATransaction.begin()
      CATransaction.setDisableActions(true)

      let root = ensureGridRootLayer()
      root.frame = self.bounds
      if resizeTransition != .preserveInFlight {
        var fromCardRect: NSRect?
        var overlayStartOffset: NSPoint = .zero
        if case .animate(let fromRect, let startOffset) = resizeTransition, shouldAnimate {
          fromCardRect = fromRect
          overlayStartOffset = startOffset
        }
        updateGridBackgroundAndMaskLayers(layout: layout, fromCardRect: fromCardRect, targetCardRect: targetCardRect, overlayStartOffset: overlayStartOffset)
      }
      updateGridPreeditAndHighlightLayers(layout: layout, shouldAnimate: shouldAnimate, expandChanged: expandChanged)
      updateGridChromeLayers(layout: layout, shouldAnimate: shouldAnimate, expandChanged: expandChanged)

      CATransaction.commit()
    }

    if shouldAnimate && expandChanged && gridAnimationState.lastViewportTopRow == 0 && layout.viewportTopRow == 0 {
      runGridReflowTransitions(layout: layout)
    }

    gridAnimationState.lastCompositionID = layout.compositionID
    gridAnimationState.lastExpanded = layout.isExpanded
    gridAnimationState.lastViewportTopRow = layout.viewportTopRow
    gridAnimationState.lastRow0Cells = layout.viewportTopRow == 0 ? (layout.visibleRows.first?.cells ?? []) : []
  }

  // swiftlint:disable:next cyclomatic_complexity
  func updateGridBackgroundAndMaskLayers(
    layout: SquirrelGridLayout,
    fromCardRect: NSRect?,
    targetCardRect: NSRect,
    overlayStartOffset: NSPoint
  ) {
    let theme = currentTheme
    let layers = gridLayers
    let darkAppearance = isEffectiveAppearanceDark
    let bgStyle = theme.resolvedGridBackgroundStyle
    let cardCornerRadius = theme.resolvedGridCornerRadius
    let useSmoothEase = (bgStyle == .glass || bgStyle == .blur)
    let shouldAnimateResize = (fromCardRect != nil)

    switch bgStyle {
    case .glass, .auto:
      layers.shadow.isHidden = true
      layers.shadow.removeAnimation(forKey: "position")
      layers.shadow.removeAnimation(forKey: "bounds")
      layers.cardClip.backgroundColor = nil
      layers.cardClip.borderWidth = 0
    case .blur:
      layers.shadow.isHidden = false
      layers.shadow.backgroundColor = NSColor.clear.cgColor
      layers.shadow.shadowOpacity = 0
      applyBoxRect(targetCardRect, from: fromCardRect, to: layers.shadow, cornerRadius: cardCornerRadius, animated: shouldAnimateResize, useEaseOut: useSmoothEase)
      let bgAlpha = theme.backgroundColor.usingColorSpace(.sRGB)?.alphaComponent ?? 1.0
      let tint = bgAlpha < 0.99 ? theme.backgroundColor : theme.backgroundColor.withAlphaComponent(darkAppearance ? 0.16 : 0.20)
      layers.cardClip.backgroundColor = tint.cgColor
      layers.cardClip.borderWidth = 0.5
      layers.cardClip.borderColor = NSColor.labelColor.withAlphaComponent(darkAppearance ? 0.20 : 0.12).cgColor
    case .solid:
      layers.shadow.isHidden = false
      layers.shadow.backgroundColor = theme.backgroundColor.cgColor
      layers.shadow.shadowOpacity = darkAppearance ? 0.42 : 0.18
      applyBoxRect(targetCardRect, from: fromCardRect, to: layers.shadow, cornerRadius: cardCornerRadius, animated: shouldAnimateResize, useEaseOut: false)
      layers.cardClip.backgroundColor = nil
      if theme.borderLineWidth > 0, let color = theme.borderColor {
        layers.cardClip.borderWidth = theme.borderLineWidth
        layers.cardClip.borderColor = color.cgColor
      } else {
        layers.cardClip.borderWidth = 0.5
        layers.cardClip.borderColor = NSColor.labelColor.withAlphaComponent(darkAppearance ? 0.15 : 0.10).cgColor
      }
    }
    applyBoxRect(targetCardRect, from: fromCardRect, to: layers.cardClip, cornerRadius: cardCornerRadius, animated: shouldAnimateResize, useEaseOut: useSmoothEase)

    if let overlayLayer = gridOverlayView.layer {
      overlayLayer.removeAnimation(forKey: "gridTextFade")
      overlayLayer.opacity = 1.0
    }
    if let fromCardRect, fromCardRect.size != layout.panelSize {
      let targetMaskRect = NSRect(origin: .zero, size: layout.panelSize)
      let fromMaskRect = NSRect(origin: .zero, size: fromCardRect.size)
      for (hostLayer, maskLayer) in [
        (gridOverlayView.layer, gridOverlayView.gridTextMaskLayer),
        (gridActivePillView.layer, gridActivePillView.gridPillMaskLayer)
      ] {
        guard let hostLayer else { continue }
        if hostLayer.mask !== maskLayer { hostLayer.mask = maskLayer }
        applyBoxRect(targetMaskRect, from: fromMaskRect, to: maskLayer, cornerRadius: cardCornerRadius, animated: true, useEaseOut: useSmoothEase)
      }
    } else {
      clearResizeMasks()
    }
    if shouldAnimateResize {
      applyOverlaySlideAnimation(fromOffset: overlayStartOffset, useEaseOut: useSmoothEase)
    } else {
      clearOverlaySlideAnimations()
    }
  }

  func applyGridHoverLayer(hoverRect: NSRect?, activeCellRect: NSRect, animated: Bool) {
    let theme = currentTheme
    let cellRadius = max(theme.hilitedCornerRadius, 4)
    if let hoverRect, hoverRect != activeCellRect {
      gridLayers.hover.isHidden = false
      gridLayers.hover.backgroundColor = theme.resolvedGridHoverBackColor.cgColor
      applyAnimatedRect(hoverRect, to: gridLayers.hover, cornerRadius: cellRadius, animated: animated)
    } else {
      gridLayers.hover.isHidden = true
    }
  }

  // swiftlint:disable:next cyclomatic_complexity
  func updateGridPreeditAndHighlightLayers(layout: SquirrelGridLayout, shouldAnimate: Bool, expandChanged: Bool) {
    let theme = currentTheme
    let layers = gridLayers
    let darkAppearance = isEffectiveAppearanceDark
    if !layout.preeditRect.isEmpty, let color = theme.preeditBackgroundColor {
      layers.preeditBg.isHidden = false
      layers.preeditBg.frame = NSRect(x: 0, y: 0, width: layout.panelSize.width, height: layout.preeditRect.maxY + theme.preeditLinespace / 2)
      layers.preeditBg.backgroundColor = color.cgColor
    } else {
      layers.preeditBg.isHidden = true
    }

    if !layout.preeditHighlightedRect.isEmpty, let color = theme.highlightedPreeditColor {
      layers.preeditHighlight.isHidden = false
      layers.preeditHighlight.frame = layout.preeditHighlightedRect
      layers.preeditHighlight.cornerRadius = max(theme.hilitedCornerRadius, 3)
      layers.preeditHighlight.backgroundColor = color.cgColor
    } else {
      layers.preeditHighlight.isHidden = true
    }

    let cellRadius = max(theme.hilitedCornerRadius, 4)
    applyGridHoverLayer(hoverRect: layout.hoveredCellRect, activeCellRect: layout.activeCellRect, animated: shouldAnimate)

    if let pillLayer = gridActivePillView.layer, layers.activeCell.superlayer !== pillLayer {
      pillLayer.addSublayer(layers.activeCell)
    }
    layers.activeCell.zPosition = 5
    layers.fallbackActiveCell.zPosition = 5

    if let color = theme.highlightedBackColor, !layout.activeCellRect.isEmpty {
      if layout.usePillTextMask {
        layers.fallbackActiveCell.isHidden = true
        gridActivePillView.isHidden = false
        gridHighlightOverlayView.isHidden = false
        layers.activeCell.isHidden = false
        layers.activeCell.backgroundColor = color.cgColor
        applyPillShadow(to: layers.activeCell, shadowSize: theme.shadowSize)
        applyAnimatedRect(layout.activeCellRect, to: layers.activeCell, cornerRadius: cellRadius, animated: shouldAnimate)
        if let hiLayer = gridHighlightOverlayView.layer {
          if hiLayer.mask !== gridHighlightOverlayView.gridActiveTextMaskLayer {
            hiLayer.mask = gridHighlightOverlayView.gridActiveTextMaskLayer
          }
          applyAnimatedRect(layout.activeCellRect, to: gridHighlightOverlayView.gridActiveTextMaskLayer, cornerRadius: cellRadius, animated: shouldAnimate)
        }
      } else {
        gridActivePillView.isHidden = true
        gridHighlightOverlayView.isHidden = true
        layers.activeCell.isHidden = true
        layers.fallbackActiveCell.isHidden = false
        layers.fallbackActiveCell.backgroundColor = color.cgColor
        applyPillShadow(to: layers.fallbackActiveCell, shadowSize: theme.shadowSize)
        applyAnimatedRect(layout.activeCellRect, to: layers.fallbackActiveCell, cornerRadius: cellRadius, animated: shouldAnimate)
      }
    } else {
      gridActivePillView.isHidden = true
      gridHighlightOverlayView.isHidden = true
      layers.activeCell.isHidden = true
      layers.fallbackActiveCell.isHidden = true
    }

    // Active row highlight/border: keep border above pill when usePillTextMask is active.
    switch theme.gridRowStyle {
    case .border:
      if layout.usePillTextMask, let pillLayer = gridActivePillView.layer {
        if layers.activeRowBorder.superlayer !== pillLayer { pillLayer.addSublayer(layers.activeRowBorder) }
      } else if layers.activeRowBorder.superlayer !== layers.cardClip {
        layers.cardClip.addSublayer(layers.activeRowBorder)
      }
      layers.activeRowBorder.zPosition = 10
      layers.activeRowBorder.backgroundColor = nil
      layers.activeRowBorder.borderWidth = 1.5
      layers.activeRowBorder.borderColor = theme.resolvedGridRowBorderColor.cgColor
    case .native:
      if layers.activeRowBorder.superlayer !== layers.cardClip {
        layers.cardClip.insertSublayer(layers.activeRowBorder, at: 0)
      }
      layers.activeRowBorder.zPosition = 0
      layers.activeRowBorder.borderWidth = 0
      layers.activeRowBorder.backgroundColor = NSColor.labelColor.withAlphaComponent(darkAppearance ? 0.07 : 0.045).cgColor
    }
    if layout.isExpanded && !layout.activeRowRect.isEmpty {
      layers.activeRowBorder.isHidden = false
      applyAnimatedRect(layout.activeRowRect, to: layers.activeRowBorder, cornerRadius: max(cellRadius, 6), animated: shouldAnimate && gridAnimationState.lastExpanded)
      applyOpacity(1, to: layers.activeRowBorder, animated: shouldAnimate && expandChanged)
    } else {
      applyOpacity(0, to: layers.activeRowBorder, animated: shouldAnimate && expandChanged)
      if !shouldAnimate || !expandChanged {
        layers.activeRowBorder.isHidden = true
      }
    }
  }

  func applyPillShadow(to layer: CALayer, shadowSize: CGFloat) {
    if shadowSize > 0 {
      layer.shadowColor = NSColor.black.cgColor
      layer.shadowOffset = NSSize(width: shadowSize / 2, height: shadowSize / 2)
      layer.shadowRadius = shadowSize
      layer.shadowOpacity = 0.2
    } else {
      layer.shadowOpacity = 0
    }
  }

  func updateGridChromeLayers(layout: SquirrelGridLayout, shouldAnimate: Bool, expandChanged: Bool) {
    let theme = currentTheme
    let layers = gridLayers
    if let divRect = layout.chevronDividerRect {
      layers.divider.isHidden = false
      layers.divider.frame = divRect
      layers.divider.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
    } else {
      layers.divider.isHidden = true
    }

    if let buttonRect = layout.expandButtonRect {
      layers.chevron.isHidden = false
      let chevronColor = (theme.labelAttrs[.foregroundColor] as? NSColor) ?? NSColor.secondaryLabelColor
      layers.chevron.strokeColor = chevronColor.cgColor
      let halfW: CGFloat = 4.0
      let halfH: CGFloat = 2.2
      let chevronPath = CGMutablePath()
      chevronPath.move(to: NSPoint(x: -halfW, y: -halfH))
      chevronPath.addLine(to: NSPoint(x: 0, y: halfH))
      chevronPath.addLine(to: NSPoint(x: halfW, y: -halfH))
      layers.chevron.path = chevronPath
      layers.chevron.bounds = NSRect(x: -halfW - 2, y: -halfH - 2, width: (halfW + 2) * 2, height: (halfH + 2) * 2)
      layers.chevron.position = NSPoint(x: buttonRect.midX, y: buttonRect.midY)

      let targetAngle: CGFloat = layout.isExpanded ? .pi : 0
      let fromAngle = (layers.chevron.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? (gridAnimationState.lastExpanded ? .pi : 0)
      layers.chevron.transform = CATransform3DMakeRotation(targetAngle, 0, 0, 1)
      if shouldAnimate && expandChanged {
        let rotAnim = CABasicAnimation(keyPath: "transform.rotation.z")
        rotAnim.fromValue = fromAngle
        rotAnim.toValue = targetAngle
        rotAnim.duration = 0.14
        rotAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layers.chevron.add(rotAnim, forKey: "chevronRotation")
      } else {
        layers.chevron.removeAnimation(forKey: "chevronRotation")
      }
    } else {
      layers.chevron.isHidden = true
    }
  }

  func runGridReflowTransitions(layout: SquirrelGridLayout) {
    let prevRow0ByIndex = Dictionary(uniqueKeysWithValues: gridAnimationState.lastRow0Cells.map { ($0.globalIndex, $0.frame.minX) })
    var specs = [SquirrelGridCellTransitionSpec]()

    if layout.isExpanded {
      let newRow0Cells = layout.visibleRows.first?.cells ?? []
      let row0PushedDown = gridAnimationState.lastRow0Cells.count > newRow0Cells.count

      for cell in newRow0Cells {
        if let prevX = prevRow0ByIndex[cell.globalIndex] {
          let deltaX = prevX - cell.frame.minX
          if abs(deltaX) > 1.0 {
            specs.append(SquirrelGridCellTransitionSpec(cell: cell, fromDeltaX: deltaX, fadeIn: false))
          }
        }
      }

      if row0PushedDown && layout.visibleRows.count > 1 {
        for cell in layout.visibleRows[1].cells {
          specs.append(SquirrelGridCellTransitionSpec(cell: cell, fromDeltaX: -24.0, fadeIn: true))
        }
      }
    } else {
      let newRow0Cells = layout.visibleRows.first?.cells ?? []
      for cell in newRow0Cells {
        if let prevX = prevRow0ByIndex[cell.globalIndex] {
          let deltaX = prevX - cell.frame.minX
          if abs(deltaX) > 1.0 {
            specs.append(SquirrelGridCellTransitionSpec(cell: cell, fromDeltaX: deltaX, fadeIn: false))
          }
        } else {
          specs.append(SquirrelGridCellTransitionSpec(cell: cell, fromDeltaX: 24.0, fadeIn: true))
        }
      }
    }

    if !specs.isEmpty {
      gridOverlayView.runCellTransitions(specs, clipRect: layout.gridContentRect, cellPaddingX: layout.cellPaddingX)
      if !gridHighlightOverlayView.isHidden {
        gridHighlightOverlayView.runCellTransitions(specs, clipRect: layout.gridContentRect, cellPaddingX: layout.cellPaddingX)
      }
    }
  }
}
