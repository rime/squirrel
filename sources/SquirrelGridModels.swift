//
//  SquirrelGridModels.swift
//  Squirrel
//

import AppKit

struct SquirrelGridCandidate: Equatable {
  let globalIndex: Int
  let text: String
  let comment: String
}

struct SquirrelGridCell {
  let globalIndex: Int
  let cellIndexInRow: Int
  let colSpan: Int
  let text: String
  let comment: String
  var xOffset: CGFloat = 0
  var width: CGFloat = 0
  var frame: NSRect = .zero
  var attributedString: NSAttributedString = NSAttributedString()
  var highlightedAttributedString: NSAttributedString = NSAttributedString()
}

struct SquirrelGridRow {
  let rowIndex: Int
  var cells: [SquirrelGridCell]
  var frame: NSRect = .zero
}

struct SquirrelGridPackedRows {
  let allRows: [SquirrelGridRow]
  let hasHiddenCollapsedCandidates: Bool
  let totalGridWidth: CGFloat
  let isExpanded: Bool
  let maxColumns: Int
  let expandedColumns: Int
  let candidateCount: Int
}

struct SquirrelGridPackConfig {
  let maxColumns: Int
  let expandedColumns: Int
  let isExpanded: Bool
  let targetGridWidth: CGFloat
  let maxRowWidth: CGFloat
  let unitRefWidth: CGFloat
  let colGap: CGFloat
}

struct SquirrelGridLayoutBuildInput {
  let compositionID: Int
  let preedit: String
  let selRange: NSRange
  let selectLabels: [String]
  let activeRow: Int
  let activeCellIndexInRow: Int
  let viewportTopRow: Int
  let hoveredGlobalIndex: Int?
  let hasMore: Bool
  let specialCommentIndices: [ReservedPropertyKey: Set<Int>]
  let theme: SquirrelTheme
  let maxRowWidth: CGFloat
  let outerPadX: CGFloat
  let outerPadY: CGFloat
  let cellPadX: CGFloat
  let cellPadY: CGFloat
  let rowGap: CGFloat
  let rowBorderInsetX: CGFloat
  let rowBorderInsetY: CGFloat
  let chevronSlotWidth: CGFloat
}

struct SquirrelGridLayout {
  let compositionID: Int
  let isExpanded: Bool
  let usePillTextMask: Bool
  let allRows: [SquirrelGridRow]
  let visibleRows: [SquirrelGridRow]
  let viewportTopRow: Int
  let activeRow: Int
  let activeCellIndexInRow: Int
  let panelSize: NSSize
  let preeditAttributedString: NSAttributedString?
  let preeditRect: NSRect
  let preeditTextWidth: CGFloat
  let preeditHighlightedRect: NSRect
  let gridContentRect: NSRect
  let rowDividerRects: [NSRect]
  let activeRowRect: NSRect
  let activeCellRect: NSRect
  let hoveredCellRect: NSRect?
  let chevronDividerRect: NSRect?
  let expandButtonRect: NSRect?
  let scrollbarTrackRect: NSRect?
  let scrollbarThumbRect: NSRect?
  let cellPaddingX: CGFloat
}

struct SquirrelGridWidthKey: Hashable {
  let globalIndex: Int
  let slot: Int

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.globalIndex == rhs.globalIndex && lhs.slot == rhs.slot
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(globalIndex)
    hasher.combine(slot)
  }
}

struct SquirrelGridMeasureSignature: Equatable {
  let selectLabels: [String]
  let candidateFormat: String
  let fontName: String
  let fontSize: CGFloat
  let labelFontName: String
  let labelFontSize: CGFloat
  let commentFontName: String
  let commentFontSize: CGFloat
  let gridWidth: CGFloat
  let screenWidth: CGFloat
  let borderWidth: CGFloat
  let gridRowStyle: SquirrelTheme.GridRowStyle

  static func == (lhs: Self, rhs: Self) -> Bool {
    (lhs.selectLabels, lhs.candidateFormat, lhs.fontName, lhs.fontSize, lhs.labelFontName, lhs.labelFontSize)
      == (rhs.selectLabels, rhs.candidateFormat, rhs.fontName, rhs.fontSize, rhs.labelFontName, rhs.labelFontSize)
      && (lhs.commentFontName, lhs.commentFontSize, lhs.gridWidth, lhs.screenWidth, lhs.borderWidth, lhs.gridRowStyle)
        == (rhs.commentFontName, rhs.commentFontSize, rhs.gridWidth, rhs.screenWidth, rhs.borderWidth, rhs.gridRowStyle)
  }
}

enum SquirrelGridHitResult: Equatable {
  case candidate(globalIndex: Int, row: Int, cellIndexInRow: Int)
  case toggleExpand
  case preedit(characterIndex: Int)
  case none
}

enum SquirrelGridResizeTransition: Equatable {
  case none
  case preserveInFlight
  case animate(fromFlippedCardRect: NSRect, overlayStartOffset: NSPoint)
}

struct SquirrelGridTransitionGeometry: Equatable {
  let windowFrame: NSRect
  let needsFinalize: Bool
  let fromContentRect: NSRect
  let targetContentRect: NSRect
  let fromFlippedRect: NSRect
  let targetFlippedRect: NSRect
  let overlayStartOffset: NSPoint

  static func contentRect(for screenRect: NSRect, in windowFrame: NSRect) -> NSRect {
    NSRect(
      x: screenRect.minX - windowFrame.minX,
      y: screenRect.minY - windowFrame.minY,
      width: screenRect.width,
      height: screenRect.height
    )
  }

  static func flippedRect(for screenRect: NSRect, in windowFrame: NSRect) -> NSRect {
    NSRect(
      x: screenRect.minX - windowFrame.minX,
      y: windowFrame.maxY - screenRect.maxY,
      width: screenRect.width,
      height: screenRect.height
    )
  }

  static func screenRect(fromFlipped flippedRect: NSRect, in windowFrame: NSRect) -> NSRect {
    NSRect(
      x: windowFrame.minX + flippedRect.minX,
      y: windowFrame.maxY - flippedRect.maxY,
      width: flippedRect.width,
      height: flippedRect.height
    )
  }

  static func canAnimate(
    from fromCardScreenRect: NSRect,
    to targetCardScreenRect: NSRect,
    within screenBounds: NSRect
  ) -> Bool {
    guard !fromCardScreenRect.isEmpty, !targetCardScreenRect.isEmpty else { return false }
    let unionRect = fromCardScreenRect.union(targetCardScreenRect)
    if !screenBounds.isEmpty {
      if unionRect.height > screenBounds.height + 64 || unionRect.width > screenBounds.width + 64 {
        return false
      }
    }
    let horizontalShift = abs(targetCardScreenRect.minX - fromCardScreenRect.minX)
    let maxHorizontalShift = max(fromCardScreenRect.width, targetCardScreenRect.width) + 200
    let verticalGap = max(
      0,
      max(targetCardScreenRect.minY - fromCardScreenRect.maxY, fromCardScreenRect.minY - targetCardScreenRect.maxY)
    )
    return horizontalShift <= maxHorizontalShift && verticalGap <= 400
  }

  static func make(
    from fromCardScreenRect: NSRect,
    to targetCardScreenRect: NSRect,
    shadowPadding: CGFloat
  ) -> SquirrelGridTransitionGeometry {
    let targetWindowFrame = targetCardScreenRect.insetBy(dx: -shadowPadding, dy: -shadowPadding)
    let unionWindowFrame = fromCardScreenRect.union(targetCardScreenRect).insetBy(dx: -shadowPadding, dy: -shadowPadding)
    let fromContent = contentRect(for: fromCardScreenRect, in: unionWindowFrame)
    let targetContent = contentRect(for: targetCardScreenRect, in: unionWindowFrame)
    let fromFlipped = flippedRect(for: fromCardScreenRect, in: unionWindowFrame)
    let targetFlipped = flippedRect(for: targetCardScreenRect, in: unionWindowFrame)
    let overlayStartOffset = NSPoint(
      x: fromContent.minX - targetContent.minX,
      y: fromContent.maxY - targetContent.maxY
    )
    return SquirrelGridTransitionGeometry(
      windowFrame: unionWindowFrame,
      needsFinalize: unionWindowFrame != targetWindowFrame,
      fromContentRect: fromContent,
      targetContentRect: targetContent,
      fromFlippedRect: fromFlipped,
      targetFlippedRect: targetFlipped,
      overlayStartOffset: overlayStartOffset
    )
  }
}

struct SquirrelGridCellTransitionSpec {
  let cell: SquirrelGridCell
  let fromDeltaX: CGFloat
  let fadeIn: Bool
}

// Owns the Core Animation layers used to render the expandable candidate grid.
final class SquirrelGridLayers {
  var root: CALayer?
  let shadow = CALayer()
  let cardClip = CALayer()
  let preeditBg = CALayer()
  let preeditHighlight = CALayer()
  let hover = CALayer()
  let activeCell = CALayer()
  let fallbackActiveCell = CALayer()
  let activeRowBorder = CALayer()
  let divider = CALayer()
  let chevron = CAShapeLayer()
}
