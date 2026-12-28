import XCTest
import AppKit

final class SquirrelGridLayoutEngineTests: XCTestCase {
  private func makeCandidates(_ count: Int, textPrefix: String = "词") -> [SquirrelGridCandidate] {
    (0..<count).map { idx in
      SquirrelGridCandidate(globalIndex: idx, text: "\(textPrefix)\(idx)", comment: "")
    }
  }

  private func makeConfig(
    maxColumns: Int = 9,
    expandedColumns: Int = 0,
    isExpanded: Bool = false,
    targetGridWidth: CGFloat = 320,
    maxRowWidth: CGFloat = 600,
    unitRefWidth: CGFloat = 56,
    colGap: CGFloat = 2
  ) -> SquirrelGridPackConfig {
    SquirrelGridPackConfig(
      maxColumns: maxColumns,
      expandedColumns: expandedColumns,
      isExpanded: isExpanded,
      targetGridWidth: targetGridWidth,
      maxRowWidth: maxRowWidth,
      unitRefWidth: unitRefWidth,
      colGap: colGap
    )
  }

  func testPackRowsHandlesEmptyAndSingleCandidate() {
    let emptyPacked = SquirrelGridLayoutEngine.packRows(candidates: [], config: makeConfig()) { _, _ in 40 }
    XCTAssertTrue(emptyPacked.allRows.isEmpty)
    XCTAssertFalse(emptyPacked.hasHiddenCollapsedCandidates)

    let single = makeCandidates(1)
    let singlePacked = SquirrelGridLayoutEngine.packRows(candidates: single, config: makeConfig()) { _, _ in 40 }
    XCTAssertEqual(singlePacked.allRows.count, 1)
    XCTAssertEqual(singlePacked.allRows[0].cells.count, 1)
    XCTAssertFalse(singlePacked.hasHiddenCollapsedCandidates)
  }

  func testCollapsedPackingClampsUltraLongFirstCandidateAndTracksHidden() {
    let candidates = makeCandidates(5)
    let packed = SquirrelGridLayoutEngine.packRows(
      candidates: candidates,
      config: makeConfig(targetGridWidth: 200, maxRowWidth: 260)
    ) { cand, _ in
      cand.globalIndex == 0 ? 500 : 40
    }
    XCTAssertEqual(packed.allRows.count, 1)
    XCTAssertEqual(packed.allRows[0].cells.count, 1)
    XCTAssertEqual(packed.allRows[0].cells[0].width, 260)
    XCTAssertTrue(packed.hasHiddenCollapsedCandidates)
  }

  func testExpandedPackingUniformSlotsAndEvenColumnAlignment() {
    let candidates = [
      SquirrelGridCandidate(globalIndex: 0, text: "a", comment: ""),
      SquirrelGridCandidate(globalIndex: 1, text: "wide", comment: ""),
      SquirrelGridCandidate(globalIndex: 2, text: "b", comment: ""),
      SquirrelGridCandidate(globalIndex: 3, text: "c", comment: "")
    ]
    // 4 equal columns: totalGridWidth = 238, colGap = 2 -> slotWidth = 58
    let config = makeConfig(maxColumns: 6, expandedColumns: 4, isExpanded: true, targetGridWidth: 238, unitRefWidth: 58, colGap: 2)
    let packed = SquirrelGridLayoutEngine.packRows(candidates: candidates, config: config) { cand, _ in
      cand.text == "wide" ? 80 : 30
    }
    // Cell 0 ("a", span 1, nextCol=1). Cell 1 ("wide", span 2) at odd nextCol=1 triggers even-column alignment:
    // Cell 0 stretches to span 2, Cell 1 takes cols 2..3 (span 2). Row 0 is full!
    XCTAssertEqual(packed.allRows.count, 2)
    XCTAssertEqual(packed.allRows[0].cells.count, 2)
    XCTAssertEqual(packed.allRows[0].cells[0].colSpan, 2)
    XCTAssertEqual(packed.allRows[0].cells[1].colSpan, 2)
    XCTAssertEqual(packed.allRows[1].cells.count, 2)
  }

  func testLabelStringAndSlotIndexParity() {
    // Default digits 1..9, 0
    XCTAssertEqual(SquirrelGridLayoutEngine.labelString(for: 0, resolvedLabels: []), "1")
    XCTAssertEqual(SquirrelGridLayoutEngine.labelString(for: 9, resolvedLabels: []), "0")
    XCTAssertEqual(SquirrelGridLayoutEngine.slotIndex(for: "1", selectKeys: "", maxSlots: 10), 0)
    XCTAssertEqual(SquirrelGridLayoutEngine.slotIndex(for: "0", selectKeys: "", maxSlots: 10), 9)
    XCTAssertNil(SquirrelGridLayoutEngine.slotIndex(for: "0", selectKeys: "", maxSlots: 9))
    XCTAssertNil(SquirrelGridLayoutEngine.slotIndex(for: "1", selectKeys: "", maxSlots: 0))

    // 5 select keys with 9 columns: slot 5 displays "6" and "6" selects slot 5
    let fiveLabels = SquirrelGridLayoutEngine.explicitLabels(from: ["1", "2", "3", "4", "5"])
    XCTAssertEqual(SquirrelGridLayoutEngine.labelString(for: 5, resolvedLabels: fiveLabels), "6")
    XCTAssertEqual(SquirrelGridLayoutEngine.slotIndex(for: "6", selectKeys: "12345", maxSlots: 9), 5)

    // alternative_select_keys select by position; overflow slots fall back to their digit
    XCTAssertEqual(SquirrelGridLayoutEngine.slotIndex(for: "d", selectKeys: "asdfg", maxSlots: 5), 2)
    XCTAssertNil(SquirrelGridLayoutEngine.slotIndex(for: "3", selectKeys: "asdfg", maxSlots: 5))
    XCTAssertEqual(SquirrelGridLayoutEngine.slotIndex(for: "6", selectKeys: "asdfg", maxSlots: 9), 5)

    // Display-only labels never become keys: the digits still select
    let circleLabels = SquirrelGridLayoutEngine.explicitLabels(from: ["①", "②", "③", "④", "⑤"])
    XCTAssertEqual(SquirrelGridLayoutEngine.labelString(for: 0, resolvedLabels: circleLabels), "①")
    XCTAssertEqual(SquirrelGridLayoutEngine.slotIndex(for: "2", selectKeys: "", maxSlots: 5), 1)
    XCTAssertNil(SquirrelGridLayoutEngine.slotIndex(for: "①", selectKeys: "", maxSlots: 5))

    // Single-string explicit labels split per character
    let compactLabels = SquirrelGridLayoutEngine.explicitLabels(from: ["①②③"])
    XCTAssertEqual(compactLabels, ["①", "②", "③"])
    XCTAssertEqual(SquirrelGridLayoutEngine.labelString(for: 2, resolvedLabels: compactLabels), "③")
    XCTAssertEqual(SquirrelGridLayoutEngine.labelString(for: 3, resolvedLabels: compactLabels), "4")
  }

  func testPreeditClampingAndHitTest() {
    let theme = SquirrelTheme()
    let candidates = makeCandidates(3)
    let packed = SquirrelGridLayoutEngine.packRows(
      candidates: candidates,
      config: makeConfig(targetGridWidth: 260, maxRowWidth: 300)
    ) { _, _ in 50 }

    let longPreedit = String(repeating: "pinyin", count: 30)
    let input = SquirrelGridLayoutBuildInput(
      compositionID: 1,
      preedit: longPreedit,
      selRange: NSRange(location: 0, length: 6),
      selectLabels: [],
      activeRow: 0,
      activeCellIndexInRow: 0,
      viewportTopRow: 0,
      hoveredGlobalIndex: nil,
      hasMore: true,
      specialCommentIndices: [:],
      theme: theme,
      maxRowWidth: 300,
      outerPadX: 4,
      outerPadY: 4,
      cellPadX: 5,
      cellPadY: 2.5,
      rowGap: 3,
      rowBorderInsetX: 0,
      rowBorderInsetY: 0,
      chevronSlotWidth: 20
    )
    let layout = SquirrelGridLayoutEngine.buildLayout(packed: packed, input: input)
    XCTAssertLessThanOrEqual(layout.preeditTextWidth, 300)

    // Short preedit: clicking right-hand empty space outside preeditTextWidth must return .none
    let shortInput = SquirrelGridLayoutBuildInput(
      compositionID: 1,
      preedit: "ni",
      selRange: NSRange(location: 0, length: 2),
      selectLabels: [],
      activeRow: 0,
      activeCellIndexInRow: 0,
      viewportTopRow: 0,
      hoveredGlobalIndex: nil,
      hasMore: true,
      specialCommentIndices: [:],
      theme: theme,
      maxRowWidth: 300,
      outerPadX: 4,
      outerPadY: 4,
      cellPadX: 5,
      cellPadY: 2.5,
      rowGap: 3,
      rowBorderInsetX: 0,
      rowBorderInsetY: 0,
      chevronSlotWidth: 20
    )
    let shortLayout = SquirrelGridLayoutEngine.buildLayout(packed: packed, input: shortInput)
    let origin = NSPoint(x: 16, y: 16)

    // Hit inside preedit text
    let insidePreedit = NSPoint(x: origin.x + shortLayout.preeditRect.minX + 2, y: origin.y + shortLayout.preeditRect.midY)
    if case .preedit = SquirrelGridLayoutEngine.hitTest(point: insidePreedit, contentOrigin: origin, layout: shortLayout) {
      // ok
    } else {
      XCTFail("Expected preedit hit inside text bounds")
    }

    // The hit maps to the nearest character boundary of the laid out text
    let shortAttr = shortLayout.preeditAttributedString ?? NSAttributedString()
    XCTAssertEqual(SquirrelGridLayoutEngine.preeditCharacterIndex(atX: 0, in: shortAttr, visibleWidth: shortLayout.preeditTextWidth), 0)
    XCTAssertEqual(
      SquirrelGridLayoutEngine.preeditCharacterIndex(atX: shortLayout.preeditTextWidth, in: shortAttr, visibleWidth: shortLayout.preeditTextWidth),
      shortAttr.length
    )
    // Head-truncated preedit: the right edge is still the end of the text
    let longAttr = layout.preeditAttributedString ?? NSAttributedString()
    XCTAssertEqual(
      SquirrelGridLayoutEngine.preeditCharacterIndex(atX: layout.preeditTextWidth, in: longAttr, visibleWidth: layout.preeditTextWidth),
      longAttr.length
    )

    // Hit empty space to the right of short preedit
    let emptyRight = NSPoint(x: origin.x + shortLayout.preeditRect.minX + shortLayout.preeditTextWidth + 30, y: origin.y + shortLayout.preeditRect.midY)
    XCTAssertEqual(SquirrelGridLayoutEngine.hitTest(point: emptyRight, contentOrigin: origin, layout: shortLayout), .none)

    // Hit expand button
    if let btn = shortLayout.expandButtonRect {
      let btnPoint = NSPoint(x: origin.x + btn.midX, y: origin.y + btn.midY)
      XCTAssertEqual(SquirrelGridLayoutEngine.hitTest(point: btnPoint, contentOrigin: origin, layout: shortLayout), .toggleExpand)
    } else {
      XCTFail("Expected expandButtonRect")
    }
  }

  func testTransitionGeometryFlipBelowToAboveAndBack() {
    let pad: CGFloat = 16
    let belowRect = NSRect(x: 400, y: 60, width: 360, height: 34)
    let aboveRect = NSRect(x: 400, y: 126, width: 360, height: 190)

    // Expand: below cursor -> above cursor
    let expandUp = SquirrelGridTransitionGeometry.make(from: belowRect, to: aboveRect, shadowPadding: pad)
    XCTAssertEqual(expandUp.windowFrame, NSRect(x: 384, y: 44, width: 392, height: 288))
    XCTAssertTrue(expandUp.needsFinalize)
    XCTAssertEqual(expandUp.fromContentRect, NSRect(x: 16, y: 16, width: 360, height: 34))
    XCTAssertEqual(expandUp.targetContentRect, NSRect(x: 16, y: 82, width: 360, height: 190))
    XCTAssertEqual(expandUp.fromFlippedRect, NSRect(x: 16, y: 238, width: 360, height: 34))
    XCTAssertEqual(expandUp.targetFlippedRect, NSRect(x: 16, y: 16, width: 360, height: 190))
    // At t=0, overlay top-left must land on fromContentRect top-left
    XCTAssertEqual(expandUp.targetContentRect.minX + expandUp.overlayStartOffset.x, expandUp.fromContentRect.minX)
    XCTAssertEqual(expandUp.targetContentRect.maxY + expandUp.overlayStartOffset.y, expandUp.fromContentRect.maxY)
    XCTAssertEqual(SquirrelGridTransitionGeometry.screenRect(fromFlipped: expandUp.fromFlippedRect, in: expandUp.windowFrame), belowRect)
    XCTAssertEqual(SquirrelGridTransitionGeometry.screenRect(fromFlipped: expandUp.targetFlippedRect, in: expandUp.windowFrame), aboveRect)

    // Collapse: above cursor -> below cursor
    let collapseDown = SquirrelGridTransitionGeometry.make(from: aboveRect, to: belowRect, shadowPadding: pad)
    XCTAssertEqual(collapseDown.windowFrame, expandUp.windowFrame)
    XCTAssertTrue(collapseDown.needsFinalize)
    XCTAssertEqual(collapseDown.fromContentRect, NSRect(x: 16, y: 82, width: 360, height: 190))
    XCTAssertEqual(collapseDown.targetContentRect, NSRect(x: 16, y: 16, width: 360, height: 34))
    XCTAssertEqual(collapseDown.fromFlippedRect, NSRect(x: 16, y: 16, width: 360, height: 190))
    XCTAssertEqual(collapseDown.targetFlippedRect, NSRect(x: 16, y: 238, width: 360, height: 34))
    XCTAssertEqual(collapseDown.targetContentRect.maxY + collapseDown.overlayStartOffset.y, collapseDown.fromContentRect.maxY)
    XCTAssertGreaterThan(collapseDown.overlayStartOffset.y, 0)
  }

  func testTransitionGeometrySameSideGrowAndShrink() {
    let pad: CGFloat = 16
    // Below cursor: top edge fixed at y=334
    let collapsedBelow = NSRect(x: 200, y: 300, width: 320, height: 34)
    let expandedBelow = NSRect(x: 200, y: 144, width: 320, height: 190)

    let growBelow = SquirrelGridTransitionGeometry.make(from: collapsedBelow, to: expandedBelow, shadowPadding: pad)
    XCTAssertFalse(growBelow.needsFinalize)
    XCTAssertEqual(growBelow.fromFlippedRect.minY, pad)
    XCTAssertEqual(growBelow.targetFlippedRect.minY, pad)
    XCTAssertEqual(growBelow.overlayStartOffset, .zero)

    let shrinkBelow = SquirrelGridTransitionGeometry.make(from: expandedBelow, to: collapsedBelow, shadowPadding: pad)
    XCTAssertTrue(shrinkBelow.needsFinalize)
    // Both flipped rects stay pinned to the top (pad), while non-flipped target sits at the top of contentView
    XCTAssertEqual(shrinkBelow.fromFlippedRect.minY, pad)
    XCTAssertEqual(shrinkBelow.targetFlippedRect.minY, pad)
    XCTAssertEqual(shrinkBelow.targetContentRect.maxY, shrinkBelow.fromContentRect.maxY)
    XCTAssertEqual(shrinkBelow.overlayStartOffset, .zero)

    // Above cursor: bottom edge fixed at y=126
    let collapsedAbove = NSRect(x: 200, y: 126, width: 320, height: 34)
    let expandedAbove = NSRect(x: 200, y: 126, width: 320, height: 190)
    let growAbove = SquirrelGridTransitionGeometry.make(from: collapsedAbove, to: expandedAbove, shadowPadding: pad)
    XCTAssertFalse(growAbove.needsFinalize)
    XCTAssertEqual(growAbove.targetContentRect.maxY + growAbove.overlayStartOffset.y, growAbove.fromContentRect.maxY)
    XCTAssertEqual(growAbove.overlayStartOffset.y, -156)
  }

  func testTransitionGeometryCanAnimateBoundsGuard() {
    let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
    let belowRect = NSRect(x: 400, y: 60, width: 360, height: 34)
    let aboveRect = NSRect(x: 400, y: 126, width: 360, height: 190)
    XCTAssertTrue(SquirrelGridTransitionGeometry.canAnimate(from: belowRect, to: aboveRect, within: screen))

    // Empty rect rejected
    XCTAssertFalse(SquirrelGridTransitionGeometry.canAnimate(from: .zero, to: aboveRect, within: screen))

    // Huge cross-screen teleport rejected
    let farAway = NSRect(x: 1100, y: 700, width: 360, height: 190)
    XCTAssertFalse(SquirrelGridTransitionGeometry.canAnimate(from: belowRect, to: farAway, within: screen))
  }

  func testEvenColumnAlignmentDoesNotStretchFullMaxColumnRow() {
    let candidates = [
      SquirrelGridCandidate(globalIndex: 0, text: "a", comment: ""),
      SquirrelGridCandidate(globalIndex: 1, text: "b", comment: ""),
      SquirrelGridCandidate(globalIndex: 2, text: "c", comment: ""),
      SquirrelGridCandidate(globalIndex: 3, text: "wide", comment: "")
    ]
    // baseCols=6 (even), effectiveMaxCols=3: row 0 already has 3 cells (nextCol=3, odd).
    // Candidate 3 ("wide", span 2) must flush to row 1 without stretching cell 2 on row 0.
    let config = makeConfig(maxColumns: 3, expandedColumns: 6, isExpanded: true, targetGridWidth: 358, unitRefWidth: 58, colGap: 2)
    let packed = SquirrelGridLayoutEngine.packRows(candidates: candidates, config: config) { cand, _ in
      cand.text == "wide" ? 80 : 30
    }
    XCTAssertEqual(packed.allRows.count, 2)
    XCTAssertEqual(packed.allRows[0].cells.count, 3)
    XCTAssertEqual(packed.allRows[0].cells[2].colSpan, 1)
    XCTAssertEqual(packed.allRows[1].cells.count, 1)
    XCTAssertEqual(packed.allRows[1].cells[0].globalIndex, 3)
  }
}
