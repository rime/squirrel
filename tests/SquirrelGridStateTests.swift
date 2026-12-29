import XCTest
import AppKit

final class SquirrelGridStateTests: XCTestCase {
  private func makeRows(_ counts: [Int], width: CGFloat = 50) -> [SquirrelGridRow] {
    var rows = [SquirrelGridRow]()
    var global = 0
    for (rIdx, count) in counts.enumerated() {
      var cells = [SquirrelGridCell]()
      for cIdx in 0..<count {
        cells.append(SquirrelGridCell(
          globalIndex: global,
          cellIndexInRow: cIdx,
          colSpan: 1,
          text: "词\(global)",
          comment: "",
          xOffset: CGFloat(cIdx) * (width + 2),
          width: width
        ))
        global += 1
      }
      rows.append(SquirrelGridRow(rowIndex: rIdx, cells: cells))
    }
    return rows
  }

  private func makePacked(_ rows: [SquirrelGridRow], isExpanded: Bool, hasHiddenCollapsed: Bool = true) -> SquirrelGridPackedRows {
    SquirrelGridPackedRows(
      allRows: rows,
      hasHiddenCollapsedCandidates: hasHiddenCollapsed,
      totalGridWidth: 300,
      isExpanded: isExpanded,
      maxColumns: 5,
      expandedColumns: 5,
      candidateCount: rows.reduce(0) { $0 + $1.cells.count }
    )
  }

  func testCandidatesMatchCurrentPageDetectsDeleteAndOptionChanges() {
    var state = SquirrelGridState()
    state.candidates = [
      SquirrelGridCandidate(globalIndex: 0, text: "国", comment: ""),
      SquirrelGridCandidate(globalIndex: 1, text: "过", comment: ""),
      SquirrelGridCandidate(globalIndex: 2, text: "果", comment: "")
    ]

    XCTAssertTrue(state.candidatesMatchCurrentPage([
      SquirrelGridCandidate(globalIndex: 0, text: "国", comment: ""),
      SquirrelGridCandidate(globalIndex: 1, text: "过", comment: "")
    ], pageStart: 0))

    // Deleted candidate 0 -> shifted
    XCTAssertFalse(state.candidatesMatchCurrentPage([
      SquirrelGridCandidate(globalIndex: 0, text: "过", comment: ""),
      SquirrelGridCandidate(globalIndex: 1, text: "果", comment: "")
    ], pageStart: 0))

    // Simplified -> Traditional change
    XCTAssertFalse(state.candidatesMatchCurrentPage([
      SquirrelGridCandidate(globalIndex: 0, text: "國", comment: ""),
      SquirrelGridCandidate(globalIndex: 1, text: "過", comment: "")
    ], pageStart: 0))
  }

  func testInterpretKeyRightPassThroughOnlyWhenCaretInsidePreedit() {
    var state = SquirrelGridState()
    let rows = makeRows([3])
    state.candidates = rows[0].cells.map { SquirrelGridCandidate(globalIndex: $0.globalIndex, text: $0.text, comment: "") }
    state.packedRows = makePacked(rows, isExpanded: false, hasHiddenCollapsed: true)
    state.activeRow = 0
    state.activeCellIndex = 0

    let inside = state.interpretKey(.right, context: SquirrelGridKeyContext(isCaretInsidePreedit: true, maxColumns: 5, visibleRows: 5))
    XCTAssertEqual(inside, .passThrough)

    let atEnd = state.interpretKey(.right, context: SquirrelGridKeyContext(maxColumns: 5, visibleRows: 5))
    XCTAssertEqual(atEnd, .moveRight)
  }

  private func makeCollapsedState(cellCount: Int = 3) -> SquirrelGridState {
    var state = SquirrelGridState()
    let rows = makeRows([cellCount])
    state.candidates = rows[0].cells.map { SquirrelGridCandidate(globalIndex: $0.globalIndex, text: $0.text, comment: "") }
    state.packedRows = makePacked(rows, isExpanded: false)
    return state
  }

  func testInterpretKeySelectsByDigitAndSwallowsEmptySlots() {
    var state = makeCollapsedState()
    let collapsedContext = SquirrelGridKeyContext(maxColumns: 5, visibleRows: 5)

    // Collapsed slots matching librime's own page pass through so librime processors run first.
    XCTAssertEqual(state.interpretKey(.printable("2"), context: collapsedContext), .passThrough)
    XCTAssertEqual(state.interpretKey(.keypadDigit(3), context: collapsedContext), .passThrough)
    // Slot 4 exists in the grid but the row has only 3 cells.
    XCTAssertEqual(state.interpretKey(.printable("5"), context: collapsedContext), .consumedNoChange)
    XCTAssertEqual(state.interpretKey(.keypadDigit(5), context: collapsedContext), .consumedNoChange)
    // Beyond grid_max_columns: not a grid key at all.
    XCTAssertEqual(state.interpretKey(.printable("7"), context: collapsedContext), .passThrough)
    XCTAssertEqual(state.interpretKey(.keypadDigit(7), context: collapsedContext), .passThrough)
    XCTAssertEqual(state.interpretKey(.printable("a"), context: collapsedContext), .passThrough)

    // Expanded: digits select directly against the active row.
    state.isExpanded = true
    state.packedRows = makePacked(makeRows([3]), isExpanded: true)
    let expandedContext = SquirrelGridKeyContext(maxColumns: 5, visibleRows: 5)
    XCTAssertEqual(state.interpretKey(.printable("2"), context: expandedContext), .selectCandidate(globalIndex: 1))
    XCTAssertEqual(state.interpretKey(.keypadDigit(3), context: expandedContext), .selectCandidate(globalIndex: 2))
    XCTAssertEqual(state.interpretKey(.printable("5"), context: expandedContext), .consumedNoChange)
  }

  func testInterpretKeyUsesAlternativeSelectKeysInsteadOfLabels() {
    var state = makeCollapsedState()
    let context = SquirrelGridKeyContext(selectKeys: "asd", maxColumns: 5, visibleRows: 5)

    // Collapsed matching librime's own page delegates the select key to librime first.
    XCTAssertEqual(state.interpretKey(.printable("s"), context: context), .passThrough)
    // With alternative select keys, the digits of the first slots no longer select.
    XCTAssertEqual(state.interpretKey(.printable("2"), context: context), .passThrough)
    // The keypad still selects in librime's selector, so collapsed matching slots pass through.
    XCTAssertEqual(state.interpretKey(.keypadDigit(2), context: context), .passThrough)

    // Expanded: alternative select keys select directly on the active row.
    state.isExpanded = true
    state.packedRows = makePacked(makeRows([3]), isExpanded: true)
    XCTAssertEqual(state.interpretKey(.printable("s"), context: context), .selectCandidate(globalIndex: 1))
    XCTAssertEqual(state.interpretKey(.printable("2"), context: context), .passThrough)
    XCTAssertEqual(state.interpretKey(.keypadDigit(2), context: context), .selectCandidate(globalIndex: 1))
  }

  func testInterpretKeyLeavesSchemaSpellingKeysToRime() {
    var state = makeCollapsedState()
    // Bopomofo spells with digits and "-".
    let bopomofo = SquirrelGridKeyContext(spellerAlphabet: "1qaz2wsxedcrfv5tgbyhnujm8ik,9ol.0p;/- 6347", maxColumns: 5, visibleRows: 5)
    XCTAssertEqual(state.interpretKey(.printable("2"), context: bopomofo), .passThrough)
    // Keys outside the alphabet keep working as grid keys.
    XCTAssertEqual(state.interpretKey(.equal, context: bopomofo), .expandAndMove(targetRowDelta: 1))
    XCTAssertEqual(state.interpretKey(.down, context: bopomofo), .expandAndMove(targetRowDelta: 1))
    XCTAssertEqual(
      state.interpretKey(.equal, context: SquirrelGridKeyContext(spellerAlphabet: "abc=", maxColumns: 5, visibleRows: 5)),
      .passThrough
    )

    let rows = makeRows(Array(repeating: 3, count: 4))
    state.candidates = rows.flatMap(\.cells).map { SquirrelGridCandidate(globalIndex: $0.globalIndex, text: $0.text, comment: "") }
    state.packedRows = makePacked(rows, isExpanded: true)
    state.isExpanded = true
    state.activeRow = 2
    XCTAssertEqual(state.interpretKey(.minus, context: bopomofo), .passThrough)
    XCTAssertEqual(state.interpretKey(.minus, context: SquirrelGridKeyContext(maxColumns: 5, visibleRows: 5)), .moveVertical(rowDelta: -1))

    // Chord typing: every printable key is a chord key.
    let chord = SquirrelGridKeyContext(isChordTyping: true, maxColumns: 5, visibleRows: 5)
    XCTAssertEqual(state.interpretKey(.printable("1"), context: chord), .passThrough)
    XCTAssertEqual(state.interpretKey(.equal, context: chord), .passThrough)
  }

  func testInterpretKeyMinusIsNotAGridKeyUntilExpanded() {
    let state = makeCollapsedState()
    let context = SquirrelGridKeyContext(maxColumns: 5, visibleRows: 5)
    // Collapsed: "-" stays punctuation, matching librime's "when: paging" binding.
    XCTAssertEqual(state.interpretKey(.minus, context: context), .passThrough)
    XCTAssertEqual(state.interpretKey(.up, context: context), .consumedNoChange)
    XCTAssertEqual(state.interpretKey(.other, context: context), .passThrough)
  }

  func testInterpretKeyPassesThroughModifiedKeys() {
    let state = makeCollapsedState()
    let context = SquirrelGridKeyContext(eventModifiers: [.control], maxColumns: 5, visibleRows: 5)
    XCTAssertEqual(state.interpretKey(.down, context: context), .passThrough)
    XCTAssertEqual(state.interpretKey(.printable("1"), context: context), .passThrough)
  }

  func testPageDownMovesByFullVisibleRowsAndViewportScrollsWithMargins() {
    var state = SquirrelGridState()
    let rows = makeRows(Array(repeating: 4, count: 10))
    state.candidates = rows.flatMap(\.cells).map { SquirrelGridCandidate(globalIndex: $0.globalIndex, text: $0.text, comment: "") }
    state.packedRows = makePacked(rows, isExpanded: true)
    state.isExpanded = true

    let action = state.interpretKey(.pageDown, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5))
    XCTAssertEqual(action, .moveVertical(rowDelta: 5))

    let moved = state.applyVerticalMove(rowDelta: 5, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1)
    XCTAssertTrue(moved)
    XCTAssertEqual(state.activeRow, 5)
    // visibleRows=5, bottomMargin=1 -> maxVisualRow=3 -> viewportTopRow = 5 - 3 = 2
    XCTAssertEqual(state.viewportTopRow, 2)
  }

  func testVerticalMovePreservesPreferredCenterXAcrossUnequalRows() {
    var state = SquirrelGridState()
    let row0 = SquirrelGridRow(rowIndex: 0, cells: [
      SquirrelGridCell(globalIndex: 0, cellIndexInRow: 0, colSpan: 1, text: "a", comment: "", xOffset: 0, width: 50),
      SquirrelGridCell(globalIndex: 1, cellIndexInRow: 1, colSpan: 1, text: "b", comment: "", xOffset: 52, width: 50),
      SquirrelGridCell(globalIndex: 2, cellIndexInRow: 2, colSpan: 1, text: "c", comment: "", xOffset: 104, width: 50)
    ])
    let row1 = SquirrelGridRow(rowIndex: 1, cells: [
      SquirrelGridCell(globalIndex: 3, cellIndexInRow: 0, colSpan: 3, text: "wide", comment: "", xOffset: 0, width: 154)
    ])
    let row2 = SquirrelGridRow(rowIndex: 2, cells: [
      SquirrelGridCell(globalIndex: 4, cellIndexInRow: 0, colSpan: 1, text: "d", comment: "", xOffset: 0, width: 50),
      SquirrelGridCell(globalIndex: 5, cellIndexInRow: 1, colSpan: 1, text: "e", comment: "", xOffset: 52, width: 50),
      SquirrelGridCell(globalIndex: 6, cellIndexInRow: 2, colSpan: 1, text: "f", comment: "", xOffset: 104, width: 50)
    ])
    let rows = [row0, row1, row2]
    state.isExpanded = true
    state.activeRow = 0
    state.activeCellIndex = 2 // centerX = 129

    XCTAssertTrue(state.applyVerticalMove(rowDelta: 1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 1)
    XCTAssertEqual(state.activeCellIndex, 0)

    XCTAssertTrue(state.applyVerticalMove(rowDelta: 1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 2)
    XCTAssertEqual(state.activeCellIndex, 2) // Restores column 2!
  }

  func testCollapsePreservingMapsIndexAndClampsOutOfBounds() {
    var state = SquirrelGridState()
    state.isExpanded = true
    state.activeRow = 99
    state.activeCellIndex = 99
    state.preferredCenterX = 120

    let collapsed = makeRows([3])
    state.clampSelection(to: collapsed)
    XCTAssertEqual(state.activeRow, 0)
    XCTAssertEqual(state.activeCellIndex, 2)

    state.collapsePreserving(globalIndex: 1, collapsedRows: collapsed)
    XCTAssertFalse(state.isExpanded)
    XCTAssertEqual(state.activeRow, 0)
    XCTAssertEqual(state.activeCellIndex, 1)
    XCTAssertNil(state.preferredCenterX)

    // Global index not in collapsed row 0 falls back to 0
    state.collapsePreserving(globalIndex: 10, collapsedRows: collapsed)
    XCTAssertEqual(state.activeCellIndex, 0)
  }

  func testMinusAndEqualPagingRespectGridPagingMode() {
    var state = SquirrelGridState()
    let rows = makeRows(Array(repeating: 4, count: 10))
    state.candidates = rows.flatMap(\.cells).map { SquirrelGridCandidate(globalIndex: $0.globalIndex, text: $0.text, comment: "") }
    state.packedRows = makePacked(rows, isExpanded: false)
    state.isExpanded = false

    // Default (.row): '=' when collapsed expands and moves +1 row
    XCTAssertEqual(
      state.interpretKey(.equal, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5)),
      .expandAndMove(targetRowDelta: 1)
    )

    state.packedRows = makePacked(rows, isExpanded: true)
    state.isExpanded = true
    state.activeRow = 2

    // Default (.row): '=' and '-' step by 1 row, while PageDown/PageUp still page by visibleRows
    XCTAssertEqual(
      state.interpretKey(.equal, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5)),
      .moveVertical(rowDelta: 1)
    )
    XCTAssertEqual(
      state.interpretKey(.minus, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5)),
      .moveVertical(rowDelta: -1)
    )
    XCTAssertEqual(
      state.interpretKey(.pageDown, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5)),
      .moveVertical(rowDelta: 5)
    )
    XCTAssertEqual(
      state.interpretKey(.pageUp, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5)),
      .moveVertical(rowDelta: -5)
    )

    state.activeRow = 0
    XCTAssertEqual(
      state.interpretKey(.minus, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5)),
      .collapse
    )

    // .page mode: '=' when collapsed expands +1, when expanded moves +visibleRows / -visibleRows
    state.isExpanded = false
    state.packedRows = makePacked(rows, isExpanded: false)
    XCTAssertEqual(
      state.interpretKey(.equal, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5, pagingMode: .page)),
      .expandAndMove(targetRowDelta: 1)
    )

    state.isExpanded = true
    state.packedRows = makePacked(rows, isExpanded: true)
    state.activeRow = 6
    XCTAssertEqual(
      state.interpretKey(.equal, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5, pagingMode: .page)),
      .moveVertical(rowDelta: 5)
    )
    XCTAssertEqual(
      state.interpretKey(.minus, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5, pagingMode: .page)),
      .moveVertical(rowDelta: -5)
    )

    state.activeRow = 0
    XCTAssertEqual(
      state.interpretKey(.minus, context: SquirrelGridKeyContext(maxColumns: 4, visibleRows: 5, pagingMode: .page)),
      .collapse
    )
  }

  func testCandidatesMatchCurrentPageDetectsShrunkLastPage() {
    var state = SquirrelGridState()
    state.candidates = (0..<6).map { SquirrelGridCandidate(globalIndex: $0, text: "词\($0)", comment: "") }
    state.cellWidthCache[SquirrelGridWidthKey(globalIndex: 0, slot: 0)] = 42

    let prefix = Array(state.candidates.prefix(3))
    XCTAssertTrue(state.candidatesMatchCurrentPage(prefix, pageStart: 0, isLastPage: false))
    XCTAssertFalse(state.candidatesMatchCurrentPage(prefix, pageStart: 0, isLastPage: true))
    XCTAssertTrue(state.candidatesMatchCurrentPage(state.candidates, pageStart: 0, isLastPage: true))

    state.invalidateCandidates(preservingExpanded: true)
    XCTAssertTrue(state.cellWidthCache.isEmpty)
  }

  func testSelectCandidateUpdatesSelectionAndViewport() {
    var state = SquirrelGridState()
    state.isExpanded = true
    let rows = makeRows(Array(repeating: 3, count: 8))

    XCTAssertTrue(state.selectCandidate(globalIndex: 17, in: rows, visibleRows: 4, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 5)
    XCTAssertEqual(state.activeCellIndex, 2)
    XCTAssertEqual(state.viewportTopRow, 3)
    XCTAssertNotNil(state.preferredCenterX)

    XCTAssertFalse(state.selectCandidate(globalIndex: 999, in: rows, visibleRows: 4, topMargin: 1, bottomMargin: 1))
  }

  func testInterpretKeyCollapsedDelegatesMatchingRimePageAndHandlesOverflow() {
    let state = makeCollapsedState(cellCount: 8)
    let page0Context = SquirrelGridKeyContext(rimePageStart: 0, rimePageSize: 5, maxColumns: 9, visibleRows: 5)

    // Matching librime page 0 slot -> passThrough so librime processors run first.
    XCTAssertEqual(state.interpretKey(.printable("2"), context: page0Context), .passThrough)
    XCTAssertEqual(state.interpretKey(.keypadDigit(2), context: page0Context), .passThrough)
    // Slot 5 is beyond librime's page_size (5) -> grid selects globalIndex 5 directly.
    XCTAssertEqual(state.interpretKey(.printable("6"), context: page0Context), .selectCandidate(globalIndex: 5))
    XCTAssertEqual(state.interpretKey(.keypadDigit(6), context: page0Context), .selectCandidate(globalIndex: 5))
    // Slot 8 is beyond the 8 visible cells -> swallowed.
    XCTAssertEqual(state.interpretKey(.printable("9"), context: page0Context), .consumedNoChange)
    XCTAssertEqual(state.interpretKey(.keypadDigit(9), context: page0Context), .consumedNoChange)

    // After highlighting past page 0 (rimePageStart == 5), slot 0 no longer matches librime's page.
    let page1Context = SquirrelGridKeyContext(rimePageStart: 5, rimePageSize: 5, maxColumns: 9, visibleRows: 5)
    XCTAssertEqual(state.interpretKey(.printable("1"), context: page1Context), .selectCandidate(globalIndex: 0))
    XCTAssertEqual(state.interpretKey(.keypadDigit(1), context: page1Context), .selectCandidate(globalIndex: 0))
  }

  func testInterpretKeyCollapsedHandlesShortAlternativeSelectKeysOverflow() {
    let state = makeCollapsedState(cellCount: 4)
    let context = SquirrelGridKeyContext(selectKeys: "asd", rimePageStart: 0, rimePageSize: 5, maxColumns: 5, visibleRows: 5)

    // Slot 0 matches select_keys ("a") and librime's current page -> passThrough.
    XCTAssertEqual(state.interpretKey(.printable("a"), context: context), .passThrough)
    // Slot 3 is beyond select_keys.count (3) -> grid handles it because librime won't fall back to digits.
    XCTAssertEqual(state.interpretKey(.printable("4"), context: context), .selectCandidate(globalIndex: 3))
    // Slot 4 is empty -> swallowed.
    XCTAssertEqual(state.interpretKey(.printable("5"), context: context), .consumedNoChange)
  }

  func testInterpretKeyCollapsedPassesRecognizerInputsToRime() {
    let patterns = [
      "^R[0-9]+[.]?[0-9]*",
      "^N[0-9]{1,8}",
      "^cC.+",
      "^(www[.]|https?:).*$",
      "[A-Z][-_+.'0-9A-Za-z]*$"
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    let state = makeCollapsedState(cellCount: 3)

    func context(input: String) -> SquirrelGridKeyContext {
      SquirrelGridKeyContext(
        rawInput: input,
        caretByteOffset: input.utf8.count,
        recognizerPatterns: patterns,
        maxColumns: 5,
        visibleRows: 5
      )
    }

    XCTAssertEqual(state.interpretKey(.printable("1"), context: context(input: "R")), .passThrough)
    // Keypad slot 0 matches librime's current page 1-to-1 -> passThrough.
    XCTAssertEqual(state.interpretKey(.keypadDigit(1), context: context(input: "R")), .passThrough)
    // Even for an empty slot (slot 4 >= 3 visible cells), printable recognizer input goes to librime.
    XCTAssertEqual(state.interpretKey(.printable("5"), context: context(input: "R")), .passThrough)
    // librime's Recognizer ignores XK_KP_* while Selector accepts it, so empty keypad slots stay swallowed.
    XCTAssertEqual(state.interpretKey(.keypadDigit(5), context: context(input: "R")), .consumedNoChange)
    XCTAssertEqual(state.interpretKey(.printable("5"), context: context(input: "R1234.")), .passThrough)
    XCTAssertEqual(state.interpretKey(.printable("2"), context: context(input: "N")), .passThrough)
    XCTAssertEqual(state.interpretKey(.printable("1"), context: context(input: "cC")), .passThrough)
    XCTAssertEqual(state.interpretKey(.equal, context: context(input: "cC1+2")), .passThrough)
    XCTAssertEqual(state.interpretKey(.printable("1"), context: context(input: "www.")), .passThrough)

    // Normal inputs keep '=' expanding the grid and empty-slot digits swallowed.
    XCTAssertEqual(state.interpretKey(.equal, context: context(input: "nihao")), .expandAndMove(targetRowDelta: 1))
    XCTAssertEqual(state.interpretKey(.equal, context: context(input: "ni;o")), .expandAndMove(targetRowDelta: 1))
    XCTAssertEqual(state.interpretKey(.equal, context: context(input: "Mac")), .expandAndMove(targetRowDelta: 1))
    XCTAssertEqual(state.interpretKey(.printable("5"), context: context(input: "nihao")), .consumedNoChange)
  }

  func testRecognizerEmptyPatternCaretMidInputExhaustionAndExpandedMode() {
    // Foundation rejects "" outright (throwing Code=2048), so filtered/failed patterns yield [].
    XCTAssertNil(try? NSRegularExpression(pattern: ""))
    let emptyPatterns = [""].compactMap { pattern -> NSRegularExpression? in
      guard !pattern.isEmpty else { return nil }
      return try? NSRegularExpression(pattern: pattern)
    }
    let emptyContext = SquirrelGridKeyContext(
      rawInput: "R",
      caretByteOffset: 1,
      recognizerPatterns: emptyPatterns,
      maxColumns: 5,
      visibleRows: 5
    )
    XCTAssertFalse(emptyContext.isRecognizerInput("1"))

    let patterns = [
      "^R[0-9]+[.]?[0-9]*",
      "^N[0-9]{1,8}",
      "^cC.+",
      "[A-Z][-_+.'0-9A-Za-z]*$"
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    var state = makeCollapsedState(cellCount: 3)

    // Caret mid-input matching "^R..." passes through; non-matching mid-input swallows empty slot.
    let midMatch = SquirrelGridKeyContext(
      rawInput: "R12",
      caretByteOffset: 1,
      recognizerPatterns: patterns,
      maxColumns: 5,
      visibleRows: 5
    )
    XCTAssertEqual(state.interpretKey(.printable("3"), context: midMatch), .passThrough)

    let midNonMatch = SquirrelGridKeyContext(
      rawInput: "nihaoA",
      caretByteOffset: 2,
      recognizerPatterns: patterns,
      maxColumns: 5,
      visibleRows: 5
    )
    XCTAssertEqual(state.interpretKey(.printable("5"), context: midNonMatch), .consumedNoChange)

    // Pattern exhaustion: "N20261228" already has 8 digits; inserting "5" no longer covers "^N[0-9]{1,8}".
    // Isolate "^N[0-9]{1,8}" (rime-ice disables the uppercase "[A-Z]..." pattern with "").
    let lunarPatterns = ["^N[0-9]{1,8}"].compactMap { try? NSRegularExpression(pattern: $0) }
    let exhausted = SquirrelGridKeyContext(
      rawInput: "N20261228",
      caretByteOffset: 9,
      recognizerPatterns: lunarPatterns,
      maxColumns: 5,
      visibleRows: 5
    )
    XCTAssertEqual(state.interpretKey(.printable("5"), context: exhausted), .consumedNoChange)

    // Expanded mode keeps grid navigation and direct selection even for recognizer-shaped inputs.
    state.isExpanded = true
    state.packedRows = makePacked(makeRows([3, 3]), isExpanded: true)
    let expandedNumber = SquirrelGridKeyContext(
      rawInput: "R1234.",
      caretByteOffset: 6,
      recognizerPatterns: patterns,
      maxColumns: 5,
      visibleRows: 5
    )
    XCTAssertEqual(state.interpretKey(.printable("2"), context: expandedNumber), .selectCandidate(globalIndex: 1))

    let expandedCalc = SquirrelGridKeyContext(
      rawInput: "cC1+2",
      caretByteOffset: 5,
      recognizerPatterns: patterns,
      maxColumns: 5,
      visibleRows: 5
    )
    XCTAssertEqual(state.interpretKey(.equal, context: expandedCalc), .moveVertical(rowDelta: 1))
  }

  func testMovingDownFromLongFirstCandidateStaysInFirstColumn() {
    var state = SquirrelGridState()
    state.isExpanded = true
    var rows = makeRows([1, 8])
    rows[0] = SquirrelGridRow(rowIndex: 0, cells: [SquirrelGridCell(
      globalIndex: 0, cellIndexInRow: 0, colSpan: 3, text: "我在试一试输入法", comment: "", xOffset: 0, width: 154
    )])

    XCTAssertTrue(state.applyVerticalMove(rowDelta: 1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 1)
    XCTAssertEqual(state.activeCellIndex, 0)
  }

  func testVerticalHistoryPreservedWhenReturningThroughLongFirstCandidate() {
    let row0 = SquirrelGridRow(rowIndex: 0, cells: [
      SquirrelGridCell(globalIndex: 0, cellIndexInRow: 0, colSpan: 3, text: "我在试一试输入法", comment: "", xOffset: 0, width: 154)
    ])
    let row1 = SquirrelGridRow(rowIndex: 1, cells: [
      SquirrelGridCell(globalIndex: 1, cellIndexInRow: 0, colSpan: 1, text: "a", comment: "", xOffset: 0, width: 50),
      SquirrelGridCell(globalIndex: 2, cellIndexInRow: 1, colSpan: 1, text: "b", comment: "", xOffset: 52, width: 50),
      SquirrelGridCell(globalIndex: 3, cellIndexInRow: 2, colSpan: 1, text: "c", comment: "", xOffset: 104, width: 50)
    ])
    let rows = [row0, row1]

    var state = SquirrelGridState()
    state.isExpanded = true
    XCTAssertTrue(state.selectCandidate(globalIndex: 2, in: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 1)
    XCTAssertEqual(state.activeCellIndex, 1)

    // Up to wide cell 0, then back down -> returns to cell 1.
    XCTAssertTrue(state.applyVerticalMove(rowDelta: -1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 0)
    XCTAssertEqual(state.activeCellIndex, 0)
    XCTAssertTrue(state.applyVerticalMove(rowDelta: 1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 1)
    XCTAssertEqual(state.activeCellIndex, 1)

    // Right to cell 2, up to wide cell 0, then back down -> returns to cell 2.
    XCTAssertTrue(state.applyRightMove(rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeCellIndex, 2)
    XCTAssertTrue(state.applyVerticalMove(rowDelta: -1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 0)
    XCTAssertEqual(state.activeCellIndex, 0)
    XCTAssertTrue(state.applyVerticalMove(rowDelta: 1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 1)
    XCTAssertEqual(state.activeCellIndex, 2)

    // Left twice back to cell 0, up to wide cell 0, then back down -> returns to cell 0.
    XCTAssertTrue(state.applyLeftMove(rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertTrue(state.applyLeftMove(rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeCellIndex, 0)
    XCTAssertTrue(state.applyVerticalMove(rowDelta: -1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 0)
    XCTAssertEqual(state.activeCellIndex, 0)
    XCTAssertTrue(state.applyVerticalMove(rowDelta: 1, rows: rows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 1)
    XCTAssertEqual(state.activeCellIndex, 0)
  }

  func testSelectCandidateZeroOnWideFirstCellAndExpandedRelocation() {
    let expandedRow0 = SquirrelGridRow(rowIndex: 0, cells: [
      SquirrelGridCell(globalIndex: 0, cellIndexInRow: 0, colSpan: 3, text: "我在试一试输入法", comment: "", xOffset: 0, width: 154)
    ])
    let expandedRow1 = SquirrelGridRow(rowIndex: 1, cells: [
      SquirrelGridCell(globalIndex: 1, cellIndexInRow: 0, colSpan: 1, text: "a", comment: "", xOffset: 0, width: 50),
      SquirrelGridCell(globalIndex: 2, cellIndexInRow: 1, colSpan: 1, text: "b", comment: "", xOffset: 52, width: 50),
      SquirrelGridCell(globalIndex: 3, cellIndexInRow: 2, colSpan: 1, text: "c", comment: "", xOffset: 104, width: 50)
    ])
    let expandedRow2 = SquirrelGridRow(rowIndex: 2, cells: [
      SquirrelGridCell(globalIndex: 4, cellIndexInRow: 0, colSpan: 1, text: "d", comment: "", xOffset: 0, width: 50),
      SquirrelGridCell(globalIndex: 5, cellIndexInRow: 1, colSpan: 1, text: "e", comment: "", xOffset: 52, width: 50),
      SquirrelGridCell(globalIndex: 6, cellIndexInRow: 2, colSpan: 1, text: "f", comment: "", xOffset: 104, width: 50)
    ])
    let expandedRows = [expandedRow0, expandedRow1, expandedRow2]

    // selectCandidate(0) on wide first cell followed by vertical move lands on row 1 cell 0.
    var state = SquirrelGridState()
    state.isExpanded = true
    XCTAssertTrue(state.selectCandidate(globalIndex: 0, in: expandedRows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertTrue(state.applyVerticalMove(rowDelta: 1, rows: expandedRows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(state.activeRow, 1)
    XCTAssertEqual(state.activeCellIndex, 0)

    // Collapsed right-move sets narrow preferredCenterX; relocating in expanded grid moves from the
    // wrapped expanded coordinate (row 1 col 1) down to row 2 col 1 instead of row 1 col 2.
    let collapsedRows = [SquirrelGridRow(rowIndex: 0, cells: [
      SquirrelGridCell(globalIndex: 0, cellIndexInRow: 0, colSpan: 1, text: "我在试一试输入法", comment: "", xOffset: 0, width: 154),
      SquirrelGridCell(globalIndex: 1, cellIndexInRow: 1, colSpan: 1, text: "a", comment: "", xOffset: 156, width: 50),
      SquirrelGridCell(globalIndex: 2, cellIndexInRow: 2, colSpan: 1, text: "b", comment: "", xOffset: 208, width: 50)
    ])]
    var expandState = SquirrelGridState()
    expandState.isExpanded = false
    expandState.packedRows = makePacked(collapsedRows, isExpanded: false)
    XCTAssertTrue(expandState.applyRightMove(rows: collapsedRows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertTrue(expandState.applyRightMove(rows: collapsedRows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(expandState.currentGlobalIndex(), 2)
    guard let target = expandState.currentGlobalIndex() else {
      XCTFail("Expected currentGlobalIndex to be non-nil")
      return
    }
    expandState.isExpanded = true
    expandState.packedRows = makePacked(expandedRows, isExpanded: true)
    XCTAssertTrue(expandState.selectCandidate(globalIndex: target, in: expandedRows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(expandState.activeRow, 1)
    XCTAssertEqual(expandState.activeCellIndex, 1)
    XCTAssertTrue(expandState.applyVerticalMove(rowDelta: 1, rows: expandedRows, visibleRows: 5, topMargin: 1, bottomMargin: 1))
    XCTAssertEqual(expandState.activeRow, 2)
    XCTAssertEqual(expandState.activeCellIndex, 1)
  }
}
