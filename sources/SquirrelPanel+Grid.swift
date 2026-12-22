//
//  SquirrelPanel+Grid.swift
//  Squirrel
//

import AppKit

// Grid-only presentation state of the panel. It is kept in one place so that the classic
// panel code only has to reset it.
struct SquirrelGridPanelState {
  var pressedHit: SquirrelGridHitResult = .none
  var lastCardScreenRect: NSRect = .zero
  var lastWasAboveCursor = false
  var lastCompositionID: Int?
  var transitionFinalizeWorkItem: DispatchWorkItem?
  var activeTransitionTargetCardScreenRect: NSRect?
  var scrollDelta: CGFloat = 0
  var scrollTime: Date = .distantPast
}

extension SquirrelPanel {
  var isExpandableGridEnabled: Bool {
    view.currentTheme.expandableGrid && view.currentTheme.linear && !view.currentTheme.vertical
  }
  var gridMaxColumnsConfig: Int {
    view.currentTheme.gridMaxColumns
  }
  var gridExpandedColumnsConfig: Int {
    view.currentTheme.gridExpandedColumns
  }
  var gridVisibleRowsConfig: Int {
    view.currentTheme.gridVisibleRows
  }
  var gridTopMarginConfig: Int {
    view.currentTheme.gridTopMarginRows
  }
  var gridBottomMarginConfig: Int {
    view.currentTheme.gridBottomMarginRows
  }
  var gridPagingModeConfig: SquirrelTheme.GridPagingMode {
    view.currentTheme.gridPagingMode
  }

  static func makeGridGlassBackdrop() -> NSView? {
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView()
      glass.style = .regular
      glass.tintColor = nil
      glass.wantsLayer = true
      glass.isHidden = true
      return glass
    } else {
      return nil
    }
  }

  static func makeGridBlurBackdrop() -> NSVisualEffectView {
    let blur = NSVisualEffectView()
    blur.blendingMode = .behindWindow
    blur.material = .hudWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerCurve = .continuous
    blur.layer?.masksToBounds = true
    blur.isHidden = true
    return blur
  }

  // The panel is being hidden: forget everything about the grid that was on screen.
  func resetGridPresentation() {
    gridPresentation.transitionFinalizeWorkItem?.cancel()
    gridPresentation = SquirrelGridPanelState()
    view.resetGridAnimationState()
  }

  // The classic candidate list or a status message takes over the panel.
  func leaveGridPresentation() {
    gridPresentation.transitionFinalizeWorkItem?.cancel()
    gridPresentation.transitionFinalizeWorkItem = nil
    gridPresentation.activeTransitionTargetCardScreenRect = nil
    gridGlassBack?.isHidden = true
    gridBlurBack.isHidden = true
    view.gridActivePillView.isHidden = true
    view.gridHighlightOverlayView.isHidden = true
    hasShadow = true
  }

  // The slot whose label ("8") is used when measuring reference cell widths.
  static let gridReferenceLabelSlot = 7

  struct GridLayoutMetrics {
    let maxRowWidth: CGFloat
    let outerPadX: CGFloat
    let outerPadY: CGFloat
    let cellPadX: CGFloat
    let cellPadY: CGFloat
    let colGap: CGFloat
    let rowGap: CGFloat
    let rowBorderInsetX: CGFloat
    let rowBorderInsetY: CGFloat
    let chevronSlotWidth: CGFloat
  }

  struct GridPackMetrics {
    let layout: GridLayoutMetrics
    let unitRefWidth: CGFloat
    let targetGridWidth: CGFloat
  }

  func gridMeasureSignature(selectLabels: [String]) -> SquirrelGridMeasureSignature {
    currentScreen()
    let theme = view.currentTheme
    return SquirrelGridMeasureSignature(
      selectLabels: selectLabels,
      candidateFormat: theme.candidateFormat,
      fontName: theme.font.fontName,
      fontSize: theme.font.pointSize,
      labelFontName: theme.labelFont.fontName,
      labelFontSize: theme.labelFont.pointSize,
      commentFontName: theme.commentFont.fontName,
      commentFontSize: theme.commentFont.pointSize,
      gridWidth: theme.gridWidth,
      screenWidth: screenRect.width,
      borderWidth: theme.borderWidth,
      gridRowStyle: theme.gridRowStyle
    )
  }

  func gridLayoutMetrics(isExpanded: Bool) -> GridLayoutMetrics {
    currentScreen()
    let theme = view.currentTheme
    let outerPadX: CGFloat = max(3, theme.borderWidth > 0 ? min(theme.borderWidth + 2, 5) : 4)
    let outerPadY: CGFloat = max(3, theme.borderHeight > 0 ? min(theme.borderHeight + 2, 5) : 4)
    let cellPadX: CGFloat = 5
    let cellPadY: CGFloat = 2.5
    let colGap: CGFloat = 2
    let rowGap: CGFloat = isExpanded ? max(theme.linespace, 5) : max(theme.linespace, 3)
    let rowBorderInsetX: CGFloat = theme.gridRowStyle == .border ? 1.5 : 0
    let rowBorderInsetY: CGFloat = (isExpanded && theme.gridRowStyle == .border) ? 1.5 : 0
    let chevronSlotWidth: CGFloat = 20
    let maxRowWidth = max(240, screenRect.width * 0.85 - outerPadX * 2 - chevronSlotWidth - rowBorderInsetX * 2)
    return GridLayoutMetrics(
      maxRowWidth: maxRowWidth,
      outerPadX: outerPadX,
      outerPadY: outerPadY,
      cellPadX: cellPadX,
      cellPadY: cellPadY,
      colGap: colGap,
      rowGap: rowGap,
      rowBorderInsetX: rowBorderInsetX,
      rowBorderInsetY: rowBorderInsetY,
      chevronSlotWidth: chevronSlotWidth
    )
  }

  func gridPackMetrics(isExpanded: Bool, selectLabels: [String]) -> GridPackMetrics {
    let layout = gridLayoutMetrics(isExpanded: isExpanded)
    let theme = view.currentTheme
    let formatContext = SquirrelGridLayoutEngine.CellFormatContext(
      selectLabels: selectLabels,
      theme: theme,
      specialCommentIndices: [:]
    )
    let singleCharSample = SquirrelGridLayoutEngine.formatCell(
      candidate: SquirrelGridCandidate(globalIndex: -1, text: "啊", comment: ""),
      slot: Self.gridReferenceLabelSlot,
      showLabel: true,
      isHighlighted: false,
      context: formatContext
    )
    let singleCharRefW = ceil(singleCharSample.size().width) + layout.cellPadX * 2
    let twoCharSample = SquirrelGridLayoutEngine.formatCell(
      candidate: SquirrelGridCandidate(globalIndex: -1, text: "设定", comment: ""),
      slot: Self.gridReferenceLabelSlot,
      showLabel: true,
      isHighlighted: false,
      context: formatContext
    )
    let unitRefWidth = ceil(twoCharSample.size().width) + layout.cellPadX * 2

    let defaultTargetWidth = singleCharRefW * 9 + layout.colGap * 8
    let targetGridWidth: CGFloat
    if theme.gridWidth > 0 {
      let requestedContentWidth = theme.gridWidth - layout.outerPadX * 2 - layout.chevronSlotWidth - layout.rowBorderInsetX * 2
      targetGridWidth = min(layout.maxRowWidth, max(unitRefWidth * 2 + layout.colGap, requestedContentWidth))
    } else {
      targetGridWidth = min(layout.maxRowWidth, defaultTargetWidth)
    }

    return GridPackMetrics(
      layout: layout,
      unitRefWidth: unitRefWidth,
      targetGridWidth: targetGridWidth
    )
  }

  func packGridRows(state: inout SquirrelGridState, maxColumns: Int) -> SquirrelGridPackedRows {
    let theme = view.currentTheme
    let packMetrics = gridPackMetrics(isExpanded: state.isExpanded, selectLabels: state.selectLabels)
    let layoutMetrics = packMetrics.layout
    let formatContext = SquirrelGridLayoutEngine.CellFormatContext(
      selectLabels: state.selectLabels,
      theme: theme,
      specialCommentIndices: state.commentMarks
    )
    let packConfig = SquirrelGridPackConfig(
      maxColumns: maxColumns,
      expandedColumns: theme.gridExpandedColumns,
      isExpanded: state.isExpanded,
      targetGridWidth: packMetrics.targetGridWidth,
      maxRowWidth: layoutMetrics.maxRowWidth,
      unitRefWidth: packMetrics.unitRefWidth,
      colGap: layoutMetrics.colGap
    )
    // Reuse measured widths across lazy-loaded candidate batches so repacking stays O(delta N).
    func textWidth(of cand: SquirrelGridCandidate, slot: Int) -> CGFloat {
      let effectiveSlot = formatContext.hasLabelPlaceholder ? slot : 0
      let key = SquirrelGridWidthKey(globalIndex: cand.globalIndex, slot: effectiveSlot)
      if let width = state.cellWidthCache[key] {
        return width
      }
      let width = SquirrelGridLayoutEngine.formatCell(
        candidate: cand,
        slot: effectiveSlot,
        showLabel: true,
        isHighlighted: false,
        context: formatContext
      ).size().width
      state.cellWidthCache[key] = width
      return width
    }
    return SquirrelGridLayoutEngine.packRows(candidates: state.candidates, config: packConfig) { cand, slot in
      let measuredWidth: CGFloat
      if formatContext.hasLabelPlaceholder {
        // Also measure with the reference label, so that a cell is never narrower than in its sample slot.
        measuredWidth = max(textWidth(of: cand, slot: slot), textWidth(of: cand, slot: Self.gridReferenceLabelSlot))
      } else {
        measuredWidth = textWidth(of: cand, slot: 0)
      }
      return ceil(measuredWidth) + layoutMetrics.cellPadX * 2
    }
  }

  func buildGridLayout(packed: SquirrelGridPackedRows, state: SquirrelGridState) -> SquirrelGridLayout {
    let theme = view.currentTheme
    let metrics = gridLayoutMetrics(isExpanded: state.isExpanded)
    let input = SquirrelGridLayoutBuildInput(
      compositionID: state.compositionID,
      preedit: state.panelPreedit,
      selRange: state.panelSelRange,
      selectLabels: state.selectLabels,
      activeRow: state.activeRow,
      activeCellIndexInRow: state.activeCellIndex,
      viewportTopRow: state.viewportTopRow,
      hoveredGlobalIndex: state.hoveredGlobalIndex,
      hasMore: state.hasMore,
      specialCommentIndices: state.commentMarks,
      theme: theme,
      maxRowWidth: metrics.maxRowWidth,
      outerPadX: metrics.outerPadX,
      outerPadY: metrics.outerPadY,
      cellPadX: metrics.cellPadX,
      cellPadY: metrics.cellPadY,
      rowGap: metrics.rowGap,
      rowBorderInsetX: metrics.rowBorderInsetX,
      rowBorderInsetY: metrics.rowBorderInsetY,
      chevronSlotWidth: metrics.chevronSlotWidth
    )
    return SquirrelGridLayoutEngine.buildLayout(packed: packed, input: input)
  }

  func updateGridHover(globalIndex: Int?) {
    view.updateGridHover(globalIndex: globalIndex)
  }

  // swiftlint:disable:next cyclomatic_complexity
  func showGrid(_ layout: SquirrelGridLayout) {
    currentScreen()
    let theme = view.currentTheme
    let targetAppearance: NSAppearance? = (theme.native || view.darkTheme.available)
      ? NSApp.effectiveAppearance
      : NSAppearance(named: .aqua)
    if self.appearance?.name != targetAppearance?.name {
      self.appearance = targetAppearance
    }

    let boundsRect = visibleScreenRect.isEmpty ? screenRect : visibleScreenRect
    var cardScreenRect = NSRect(origin: .zero, size: layout.panelSize)
    cardScreenRect.origin = NSPoint(x: position.minX, y: position.minY - SquirrelTheme.offsetHeight - cardScreenRect.height)

    var isAboveCursor = false
    if cardScreenRect.maxX > boundsRect.maxX { cardScreenRect.origin.x = boundsRect.maxX - cardScreenRect.width }
    if cardScreenRect.minX < boundsRect.minX { cardScreenRect.origin.x = boundsRect.minX }
    if cardScreenRect.minY < boundsRect.minY {
      cardScreenRect.origin.y = position.maxY + SquirrelTheme.offsetHeight
      isAboveCursor = true
    }
    if cardScreenRect.maxY > boundsRect.maxY { cardScreenRect.origin.y = boundsRect.maxY - cardScreenRect.height }
    if cardScreenRect.minY < boundsRect.minY { cardScreenRect.origin.y = boundsRect.minY }

    let sameComp = (gridPresentation.lastCompositionID == layout.compositionID) && (gridPresentation.lastCardScreenRect != .zero)
    let animate = theme.gridAnimation && sameComp
    let flippedSide = sameComp && (isAboveCursor != gridPresentation.lastWasAboveCursor)
    let sizeChanged = sameComp && (gridPresentation.lastCardScreenRect.size != layout.panelSize)
    let pad = SquirrelView.gridShadowPadding
    let targetWindowFrame = cardScreenRect.insetBy(dx: -pad, dy: -pad)

    let keepingInFlightTransition = gridPresentation.transitionFinalizeWorkItem != nil
      && sameComp
      && (gridPresentation.activeTransitionTargetCardScreenRect == cardScreenRect)
    if !keepingInFlightTransition {
      gridPresentation.transitionFinalizeWorkItem?.cancel()
      gridPresentation.transitionFinalizeWorkItem = nil
      gridPresentation.activeTransitionTargetCardScreenRect = nil
    }

    let liveFromCardScreenRect = (!keepingInFlightTransition && animate)
      ? (view.currentPresentationCardScreenRect(in: self.frame) ?? gridPresentation.lastCardScreenRect)
      : gridPresentation.lastCardScreenRect
    let wantsGeometryAnimation = !keepingInFlightTransition
      && animate
      && (sizeChanged || flippedSide)
      && (liveFromCardScreenRect != cardScreenRect)
      && SquirrelGridTransitionGeometry.canAnimate(from: liveFromCardScreenRect, to: cardScreenRect, within: boundsRect)
    let fallbackFlipFade = !keepingInFlightTransition && animate && flippedSide && !wantsGeometryAnimation

    if self.hasShadow {
      self.hasShadow = false
    }
    if !back.isHidden {
      back.isHidden = true
    }

    let activeBack = configureGridBackdrop(theme: theme, targetAppearance: targetAppearance)
    var pendingBackEndFrame: NSRect?

    CATransaction.begin()
    CATransaction.setDisableActions(true)

    if keepingInFlightTransition {
      let curBounds = NSRect(origin: .zero, size: self.frame.size)
      let targetContentRect = SquirrelGridTransitionGeometry.contentRect(for: cardScreenRect, in: self.frame)
      let targetFlippedRect = SquirrelGridTransitionGeometry.flippedRect(for: cardScreenRect, in: self.frame)
      view.gridContentOrigin = targetFlippedRect.origin
      applyGridContainerGeometry(windowBounds: curBounds, overlayOrigin: targetContentRect.origin, overlaySize: layout.panelSize)
      view.drawGrid(layout, resizeTransition: .preserveInFlight)
    } else if wantsGeometryAnimation {
      let transition = SquirrelGridTransitionGeometry.make(
        from: liveFromCardScreenRect,
        to: cardScreenRect,
        shadowPadding: pad
      )
      if self.frame != transition.windowFrame {
        self.setFrame(transition.windowFrame, display: false)
      }
      let activeBounds = NSRect(origin: .zero, size: transition.windowFrame.size)
      view.gridContentOrigin = transition.targetFlippedRect.origin
      applyGridContainerGeometry(windowBounds: activeBounds, overlayOrigin: transition.targetContentRect.origin, overlaySize: layout.panelSize)
      view.drawGrid(
        layout,
        resizeTransition: .animate(
          fromFlippedCardRect: transition.fromFlippedRect,
          overlayStartOffset: transition.overlayStartOffset
        )
      )
      if let activeBack {
        resetBackdropFrame(activeBack, to: transition.fromContentRect)
        pendingBackEndFrame = transition.targetContentRect
      }
      gridPresentation.activeTransitionTargetCardScreenRect = cardScreenRect
      let finalizeDelay: TimeInterval = theme.resolvedGridBackgroundStyle == .solid ? 0.38 : 0.28
      let needsWindowResize = transition.needsFinalize
      let workItem = DispatchWorkItem { [weak self] in
        guard let self,
              self.view.gridLayout?.compositionID == layout.compositionID,
              self.gridPresentation.activeTransitionTargetCardScreenRect == cardScreenRect else { return }
        self.finalizeTransitionWindowFrame(
          targetWindowFrame: targetWindowFrame,
          needsWindowResize: needsWindowResize,
          layout: layout,
          activeBack: activeBack,
          pad: pad
        )
      }
      gridPresentation.transitionFinalizeWorkItem = workItem
      DispatchQueue.main.asyncAfter(deadline: .now() + finalizeDelay, execute: workItem)
    } else {
      view.gridContentOrigin = NSPoint(x: pad, y: pad)
      if self.frame != targetWindowFrame {
        self.setFrame(targetWindowFrame, display: false)
      }
      let targetBounds = NSRect(origin: .zero, size: targetWindowFrame.size)
      let targetBackFrame = NSRect(x: pad, y: pad, width: layout.panelSize.width, height: layout.panelSize.height)
      applyGridContainerGeometry(windowBounds: targetBounds, overlayOrigin: targetBackFrame.origin, overlaySize: layout.panelSize)
      view.drawGrid(layout, resizeTransition: .none)
      if let activeBack, activeBack.frame != targetBackFrame {
        resetBackdropFrame(activeBack, to: targetBackFrame)
      }
    }

    CATransaction.commit()

    if let activeBack, let endFrame = pendingBackEndFrame {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.22
        ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        activeBack.animator().frame = endFrame
      }
    }

    if fallbackFlipFade {
      self.alphaValue = 0
      if !self.isVisible {
        orderFront(nil)
      }
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.14
        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
        self.animator().alphaValue = theme.alpha
      }
    } else {
      if self.alphaValue != theme.alpha {
        alphaValue = theme.alpha
      }
      if !self.isVisible {
        orderFront(nil)
      }
    }

    gridPresentation.lastCardScreenRect = cardScreenRect
    gridPresentation.lastWasAboveCursor = isAboveCursor
    gridPresentation.lastCompositionID = layout.compositionID
  }

  // swiftlint:disable:next cyclomatic_complexity
  func handleGridEvent(_ event: NSEvent) {
    switch event.type {
    case .leftMouseDown:
      gridPresentation.pressedHit = view.gridHitTest(at: mousePosition())
    case .leftMouseUp:
      let hit = view.gridHitTest(at: mousePosition())
      if hit == gridPresentation.pressedHit {
        switch hit {
        case .toggleExpand:
          inputController?.toggleGridExpanded()
        case .candidate(let globalIndex, _, _):
          _ = inputController?.selectGridCandidate(globalIndex: globalIndex)
        case .preedit(let charIdx):
          if charIdx < caretPos {
            _ = inputController?.moveCaret(forward: true)
          } else if charIdx > caretPos {
            _ = inputController?.moveCaret(forward: false)
          }
        case .none:
          break
        }
      }
      gridPresentation.pressedHit = .none
    case .mouseEntered:
      acceptsMouseMovedEvents = true
    case .mouseExited:
      acceptsMouseMovedEvents = false
      inputController?.setGridHover(globalIndex: nil)
      gridPresentation.pressedHit = .none
    case .mouseMoved:
      let hit = view.gridHitTest(at: mousePosition())
      if case .candidate(let globalIndex, _, _) = hit {
        inputController?.setGridHover(globalIndex: globalIndex)
      } else {
        inputController?.setGridHover(globalIndex: nil)
      }
    case .scrollWheel:
      handleGridScrollEvent(event)
    default:
      break
    }
  }
}

private extension SquirrelPanel {
  func applyGridContainerGeometry(windowBounds: NSRect, overlayOrigin: NSPoint, overlaySize: NSSize) {
    if let content = contentView {
      if content.frame != windowBounds { content.frame = windowBounds }
      if content.bounds != windowBounds { content.bounds = windowBounds }
      if content.boundsRotation != 0 { content.boundsRotation = 0 }
      if content.bounds.origin != .zero { content.setBoundsOrigin(.zero) }
    }
    if view.frame != windowBounds {
      view.frame = windowBounds
    }
    let overlayFrame = NSRect(origin: overlayOrigin, size: overlaySize)
    if view.gridOverlayView.frame != overlayFrame {
      view.gridOverlayView.frame = overlayFrame
    }
    if view.gridActivePillView.frame != overlayFrame {
      view.gridActivePillView.frame = overlayFrame
    }
    if view.gridHighlightOverlayView.frame != overlayFrame {
      view.gridHighlightOverlayView.frame = overlayFrame
    }
  }

  // swiftlint:disable:next cyclomatic_complexity
  func configureGridBackdrop(theme: SquirrelTheme, targetAppearance: NSAppearance?) -> NSView? {
    let bgStyle = theme.resolvedGridBackgroundStyle
    let cardCornerRadius = theme.resolvedGridCornerRadius
    switch bgStyle {
    case .glass, .auto:
      if !gridBlurBack.isHidden { gridBlurBack.isHidden = true }
      if #available(macOS 26.0, *), let glass = gridGlassBack as? NSGlassEffectView {
        if glass.cornerRadius != cardCornerRadius { glass.cornerRadius = cardCornerRadius }
        if glass.appearance?.name != targetAppearance?.name { glass.appearance = targetAppearance }
        if glass.isHidden { glass.isHidden = false }
        return glass
      }
      return nil
    case .blur:
      if let gridGlassBack, !gridGlassBack.isHidden { gridGlassBack.isHidden = true }
      if gridBlurBack.layer?.cornerRadius != cardCornerRadius {
        gridBlurBack.layer?.cornerRadius = cardCornerRadius
      }
      if gridBlurBack.appearance?.name != targetAppearance?.name {
        gridBlurBack.appearance = targetAppearance
      }
      if gridBlurBack.isHidden { gridBlurBack.isHidden = false }
      return gridBlurBack
    case .solid:
      if let gridGlassBack, !gridGlassBack.isHidden { gridGlassBack.isHidden = true }
      if !gridBlurBack.isHidden { gridBlurBack.isHidden = true }
      return nil
    }
  }

  func resetBackdropFrame(_ activeBack: NSView, to frame: NSRect) {
    activeBack.layer?.removeAllAnimations()
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0
      ctx.allowsImplicitAnimation = false
      activeBack.animator().frame = frame
    }
    if activeBack.frame != frame {
      activeBack.frame = frame
    }
  }

  func finalizeTransitionWindowFrame(
    targetWindowFrame: NSRect,
    needsWindowResize: Bool,
    layout: SquirrelGridLayout,
    activeBack: NSView?,
    pad: CGFloat
  ) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gridPresentation.activeTransitionTargetCardScreenRect = nil
    gridPresentation.transitionFinalizeWorkItem = nil
    let finalCardRect = NSRect(x: pad, y: pad, width: layout.panelSize.width, height: layout.panelSize.height)
    if needsWindowResize {
      let finalBounds = NSRect(origin: .zero, size: targetWindowFrame.size)
      view.gridContentOrigin = finalCardRect.origin
      if self.frame != targetWindowFrame {
        self.setFrame(targetWindowFrame, display: false)
      }
      applyGridContainerGeometry(windowBounds: finalBounds, overlayOrigin: finalCardRect.origin, overlaySize: layout.panelSize)
      if let activeBack, !activeBack.isHidden, activeBack.frame != finalCardRect {
        resetBackdropFrame(activeBack, to: finalCardRect)
      }
    }
    view.finishGridResizeTransition(targetCardRect: finalCardRect)
    CATransaction.commit()
  }

  // swiftlint:disable:next cyclomatic_complexity
  func handleGridScrollEvent(_ event: NSEvent) {
    let stepThreshold: CGFloat = 24
    if event.phase == .began {
      gridPresentation.scrollDelta = 0
    } else if event.phase == .changed {
      gridPresentation.scrollDelta += event.scrollingDeltaY
      var steps = 0
      while abs(gridPresentation.scrollDelta) >= stepThreshold {
        if gridPresentation.scrollDelta > 0 {
          steps -= 1
          gridPresentation.scrollDelta -= stepThreshold
        } else {
          steps += 1
          gridPresentation.scrollDelta += stepThreshold
        }
      }
      if steps != 0 {
        inputController?.scrollGrid(rows: steps)
      }
    } else if event.phase == .ended || (event.phase == .init(rawValue: 0) && event.momentumPhase != .init(rawValue: 0)) {
      if abs(gridPresentation.scrollDelta) > 10 {
        inputController?.scrollGrid(rows: gridPresentation.scrollDelta > 0 ? -1 : 1)
      }
      gridPresentation.scrollDelta = 0
    } else if event.phase == .init(rawValue: 0) && event.momentumPhase == .init(rawValue: 0) {
      if gridPresentation.scrollTime.timeIntervalSinceNow < -1 {
        gridPresentation.scrollDelta = 0
      }
      gridPresentation.scrollTime = .now
      if (gridPresentation.scrollDelta >= 0 && event.scrollingDeltaY > 0) || (gridPresentation.scrollDelta <= 0 && event.scrollingDeltaY < 0) {
        gridPresentation.scrollDelta += event.scrollingDeltaY
      } else {
        gridPresentation.scrollDelta = 0
      }
      if abs(gridPresentation.scrollDelta) > 10 {
        inputController?.scrollGrid(rows: gridPresentation.scrollDelta > 0 ? -1 : 1)
        gridPresentation.scrollDelta = 0
      }
    } else {
      gridPresentation.scrollDelta += event.scrollingDeltaY
    }
  }
}
