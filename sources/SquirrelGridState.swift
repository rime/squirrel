//
//  SquirrelGridState.swift
//  Squirrel
//

import AppKit

enum SquirrelGridKeyEvent: Equatable {
  case down
  // swiftlint:disable:next identifier_name
  case up
  case left
  case right
  case pageDown
  case pageUp
  case equal
  case minus
  case printable(String)
  case keypadDigit(Int)
  case other
}

enum SquirrelGridKeyResult: Equatable {
  case passThrough
  case consumedNoChange
  case selectCandidate(globalIndex: Int)
  case expandAndMove(targetRowDelta: Int)
  case moveVertical(rowDelta: Int)
  case moveRight
  case moveLeft
  case collapse
}

// What interpretKey needs to know about the key press, the active schema and the grid settings.
struct SquirrelGridKeyContext {
  var eventModifiers: NSEvent.ModifierFlags = []
  var isCaretInsidePreedit = false
  // "_chord_typing" is on: printable keys are chord keys and belong to librime.
  var isChordTyping = false
  // "speller/alphabet" of the active schema.
  var spellerAlphabet = ""
  // "menu/alternative_select_keys" of the active schema; empty when 1-9 and 0 select candidates.
  var selectKeys = ""
  var rawInput = ""
  var caretByteOffset = 0
  // Compiled "recognizer/patterns/*" regexes of the active schema.
  var recognizerPatterns: [NSRegularExpression] = []
  // Global index of librime's current page start (page_no * page_size) and its page_size.
  var rimePageStart = 0
  var rimePageSize = 5
  var maxColumns = 1
  var visibleRows = 1
  var pagingMode: SquirrelTheme.GridPagingMode = .row

  // Keys the schema spells with must reach librime untouched, even when they look like select
  // or paging keys: bopomofo, for example, spells with digits and "-".
  func isSchemaKey(_ keyChar: String) -> Bool {
    isChordTyping || (!keyChar.isEmpty && spellerAlphabet.contains(keyChar))
  }

  // Checks whether inserting `keyChar` at `caretByteOffset` matches any schema
  // `recognizer/patterns` regex over the newly typed character (e.g. R1234.5, N20261228, cC1+2=, url).
  // Note: `rawInput` is the full composition string from `rimeAPI.get_input(session)`, not only
  // the current unconfirmed tail segment, so `^`-anchored patterns match from the beginning of the full input.
  func isRecognizerInput(_ keyChar: String) -> Bool {
    guard !keyChar.isEmpty, !recognizerPatterns.isEmpty else { return false }
    let utf8 = rawInput.utf8
    let clampedOffset = max(0, min(caretByteOffset, utf8.count))
    let utf8Index = utf8.index(utf8.startIndex, offsetBy: clampedOffset)
    let insertIndex = utf8Index.samePosition(in: rawInput) ?? rawInput.endIndex
    var prospective = rawInput
    prospective.insert(contentsOf: keyChar, at: insertIndex)
    let insertedLocation = insertIndex.utf16Offset(in: rawInput)
    let insertedEnd = insertedLocation + keyChar.utf16.count
    let fullRange = NSRange(location: 0, length: prospective.utf16.count)
    for regex in recognizerPatterns {
      var matched = false
      regex.enumerateMatches(in: prospective, range: fullRange) { result, _, stop in
        guard let range = result?.range, range.location != NSNotFound else { return }
        if range.location <= insertedLocation && NSMaxRange(range) >= insertedEnd {
          matched = true
          stop.pointee = true
        }
      }
      if matched {
        return true
      }
    }
    return false
  }
}

struct SquirrelGridState {
  var isExpanded = false
  var activeRow = 0
  var activeCellIndex = 0
  var preferredCenterX: CGFloat?
  var viewportTopRow = 0
  var hoveredGlobalIndex: Int?
  var compositionKey = ""
  var compositionID = 0
  var candidates: [SquirrelGridCandidate] = []
  var hasMore = false
  var selectLabels: [String] = []
  var selectKeys = ""
  // Schema-scoped, so it survives reset().
  var spellerAlphabet = ""
  var recognizerPatterns: [NSRegularExpression] = []
  var rimePageStart = 0
  var rimePageSize = 5
  // Candidates whose comments a plugin marked (see ReservedProperty.swift), by global index.
  var commentMarks: [ReservedPropertyKey: Set<Int>] = [:]
  var packedRows: SquirrelGridPackedRows?
  var currentLayout: SquirrelGridLayout?
  var cellWidthCache: [SquirrelGridWidthKey: CGFloat] = [:]
  var measureSignature: SquirrelGridMeasureSignature?
  var panelPreedit = ""
  var panelSelRange: NSRange = .empty
  var panelCaretPos = 0

  mutating func reset() {
    isExpanded = false
    activeRow = 0
    activeCellIndex = 0
    preferredCenterX = nil
    viewportTopRow = 0
    hoveredGlobalIndex = nil
    candidates = []
    hasMore = false
    rimePageStart = 0
    commentMarks = [:]
    packedRows = nil
    currentLayout = nil
    cellWidthCache = [:]
    measureSignature = nil
    panelPreedit = ""
    panelSelRange = .empty
    panelCaretPos = 0
    compositionID &+= 1
  }

  // Forgets the composition entirely, so that the next candidates start a fresh grid.
  mutating func endComposition() {
    reset()
    compositionKey = ""
  }

  mutating func invalidateCandidates(preservingExpanded: Bool) {
    isExpanded = preservingExpanded
    candidates = []
    hasMore = false
    packedRows = nil
    currentLayout = nil
    cellWidthCache = [:]
    hoveredGlobalIndex = nil
    if !preservingExpanded {
      activeRow = 0
      activeCellIndex = 0
      viewportTopRow = 0
      preferredCenterX = nil
    }
  }

  func candidatesMatchCurrentPage(
    _ pageCandidates: [SquirrelGridCandidate],
    pageStart: Int,
    isLastPage: Bool = false
  ) -> Bool {
    guard pageStart >= 0, pageStart + pageCandidates.count <= candidates.count else {
      return false
    }
    if isLastPage && candidates.count != pageStart + pageCandidates.count {
      return false
    }
    for (offset, cand) in pageCandidates.enumerated() where candidates[pageStart + offset] != cand {
      return false
    }
    return true
  }

  mutating func clampSelection(to rows: [SquirrelGridRow]) {
    guard !rows.isEmpty else {
      activeRow = 0
      activeCellIndex = 0
      return
    }
    activeRow = max(0, min(activeRow, rows.count - 1))
    let cellCount = rows[activeRow].cells.count
    activeCellIndex = cellCount > 0 ? max(0, min(activeCellIndex, cellCount - 1)) : 0
  }

  func currentGlobalIndex() -> Int? {
    let rows = currentLayout?.allRows ?? packedRows?.allRows ?? []
    guard !rows.isEmpty else { return nil }
    let rowIdx = max(0, min(activeRow, rows.count - 1))
    let cells = rows[rowIdx].cells
    guard !cells.isEmpty else { return nil }
    let cellIdx = max(0, min(activeCellIndex, cells.count - 1))
    return cells[cellIdx].globalIndex
  }

  func locateCandidate(_ globalIndex: Int, in rows: [SquirrelGridRow]) -> (row: Int, cell: Int)? {
    for row in rows {
      if let cellIdx = row.cells.firstIndex(where: { $0.globalIndex == globalIndex }) {
        return (row.rowIndex, cellIdx)
      }
    }
    return nil
  }

  @discardableResult
  mutating func selectCandidate(
    globalIndex: Int,
    in rows: [SquirrelGridRow],
    visibleRows: Int,
    topMargin: Int,
    bottomMargin: Int
  ) -> Bool {
    guard let pos = locateCandidate(globalIndex, in: rows) else { return false }
    activeRow = pos.row
    activeCellIndex = pos.cell
    preferredCenterX = Self.columnAnchor(in: rows[pos.row], cell: pos.cell)
    if isExpanded {
      updateViewport(totalRows: rows.count, visibleRows: visibleRows, topMargin: topMargin, bottomMargin: bottomMargin)
    }
    return true
  }

  mutating func collapsePreserving(globalIndex: Int?, collapsedRows: [SquirrelGridRow]) {
    isExpanded = false
    activeRow = 0
    viewportTopRow = 0
    preferredCenterX = nil
    if let globalIndex,
       let pos = locateCandidate(globalIndex, in: collapsedRows),
       pos.row == 0 {
      activeCellIndex = pos.cell
    } else {
      activeCellIndex = 0
    }
  }

  func cellIndexInRow(_ row: SquirrelGridRow, matchingCenterX targetX: CGFloat?) -> Int {
    guard let targetX, !row.cells.isEmpty else { return 0 }
    var bestIdx = 0
    var bestDist = CGFloat.greatestFiniteMagnitude
    for (idx, cell) in row.cells.enumerated() {
      let centerX = cell.xOffset + cell.width / 2
      let dist = abs(centerX - targetX)
      if dist < bestDist {
        bestDist = dist
        bestIdx = idx
      }
    }
    return bestIdx
  }

  mutating func updateViewport(totalRows: Int, visibleRows: Int, topMargin: Int, bottomMargin: Int) {
    let clampedVisible = max(1, visibleRows)
    let clampedBottom = min(max(0, bottomMargin), max(0, clampedVisible - 1))
    let maxVisualRow = max(0, clampedVisible - 1 - clampedBottom)
    let clampedTop = min(max(0, topMargin), maxVisualRow)
    if activeRow - viewportTopRow > maxVisualRow {
      viewportTopRow = activeRow - maxVisualRow
    }
    if activeRow - viewportTopRow < clampedTop {
      viewportTopRow = activeRow - clampedTop
    }
    let maxTopRow = max(0, totalRows - clampedVisible)
    viewportTopRow = max(0, min(viewportTopRow, maxTopRow))
  }

  func canExpand() -> Bool {
    hasMore
      || (packedRows?.hasHiddenCollapsedCandidates ?? false)
      || (packedRows?.allRows.count ?? 0) > 1
  }

  mutating func applyVerticalMove(
    rowDelta: Int,
    rows: [SquirrelGridRow],
    visibleRows: Int,
    topMargin: Int,
    bottomMargin: Int
  ) -> Bool {
    guard !rows.isEmpty, rowDelta != 0 else { return false }
    clampSelection(to: rows)
    if preferredCenterX == nil {
      preferredCenterX = Self.columnAnchor(in: rows[activeRow], cell: activeCellIndex)
    }
    let newRow = max(0, min(rows.count - 1, activeRow + rowDelta))
    guard newRow != activeRow else { return false }
    activeRow = newRow
    activeCellIndex = cellIndexInRow(rows[newRow], matchingCenterX: preferredCenterX)
    updateViewport(totalRows: rows.count, visibleRows: visibleRows, topMargin: topMargin, bottomMargin: bottomMargin)
    return true
  }

  mutating func applyRightMove(rows: [SquirrelGridRow], visibleRows: Int, topMargin: Int, bottomMargin: Int) -> Bool {
    guard !rows.isEmpty else { return false }
    clampSelection(to: rows)
    let curRow = rows[activeRow]
    if activeCellIndex + 1 < curRow.cells.count {
      activeCellIndex += 1
      preferredCenterX = Self.columnAnchor(in: curRow, cell: activeCellIndex)
      return true
    } else if activeRow + 1 < rows.count {
      activeRow += 1
      activeCellIndex = 0
      preferredCenterX = Self.columnAnchor(in: rows[activeRow], cell: 0)
      updateViewport(totalRows: rows.count, visibleRows: visibleRows, topMargin: topMargin, bottomMargin: bottomMargin)
      return true
    }
    return false
  }

  mutating func applyLeftMove(rows: [SquirrelGridRow], visibleRows: Int, topMargin: Int, bottomMargin: Int) -> Bool {
    guard !rows.isEmpty else { return false }
    clampSelection(to: rows)
    if activeCellIndex > 0 {
      activeCellIndex -= 1
      preferredCenterX = Self.columnAnchor(in: rows[activeRow], cell: activeCellIndex)
      return true
    } else if activeRow > 0 {
      activeRow -= 1
      let prevRow = rows[activeRow]
      activeCellIndex = max(0, prevRow.cells.count - 1)
      preferredCenterX = Self.columnAnchor(in: prevRow, cell: activeCellIndex)
      updateViewport(totalRows: rows.count, visibleRows: visibleRows, topMargin: topMargin, bottomMargin: bottomMargin)
      return true
    }
    return false
  }
}

extension SquirrelGridState {
  // Decides what a key press does to the grid. Anything that is not a grid action is passed
  // through, so that librime keeps handling the key according to the schema.
  // swiftlint:disable:next cyclomatic_complexity
  func interpretKey(_ key: SquirrelGridKeyEvent, context: SquirrelGridKeyContext) -> SquirrelGridKeyResult {
    guard !candidates.isEmpty else { return .passThrough }
    guard context.eventModifiers.isDisjoint(with: [.command, .option, .control, .shift]) else {
      return .passThrough
    }
    let rows = currentLayout?.allRows ?? packedRows?.allRows ?? []
    guard !rows.isEmpty else { return .passThrough }
    let clampedRow = max(0, min(activeRow, rows.count - 1))
    let activeCells = rows[clampedRow].cells
    let clampedCell = activeCells.isEmpty ? 0 : max(0, min(activeCellIndex, activeCells.count - 1))

    switch key {
    case .down:
      if !isExpanded {
        return canExpand() ? .expandAndMove(targetRowDelta: 1) : .consumedNoChange
      }
      return .moveVertical(rowDelta: 1)

    case .pageDown:
      if !isExpanded {
        return canExpand() ? .expandAndMove(targetRowDelta: 1) : .consumedNoChange
      }
      return .moveVertical(rowDelta: max(1, context.visibleRows))

    case .equal:
      if context.isSchemaKey("=") || (!isExpanded && context.isRecognizerInput("=")) {
        return .passThrough
      }
      if !isExpanded {
        return canExpand() ? .expandAndMove(targetRowDelta: 1) : .consumedNoChange
      }
      let step = context.pagingMode == .page ? max(1, context.visibleRows) : 1
      return .moveVertical(rowDelta: step)

    case .up:
      guard isExpanded else { return .consumedNoChange }
      return clampedRow == 0 ? .collapse : .moveVertical(rowDelta: -1)

    case .pageUp:
      guard isExpanded else { return .consumedNoChange }
      return clampedRow == 0 ? .collapse : .moveVertical(rowDelta: -max(1, context.visibleRows))

    case .minus:
      // Like librime's default binding (minus pages up only "when: paging"), "-" is a grid key
      // only once the grid is expanded; before that it stays a punctuation or spelling key.
      guard isExpanded, !context.isSchemaKey("-") else { return .passThrough }
      let step = context.pagingMode == .page ? max(1, context.visibleRows) : 1
      return clampedRow == 0 ? .collapse : .moveVertical(rowDelta: -step)

    case .right:
      if !isExpanded && clampedCell == 0 && context.isCaretInsidePreedit {
        return .passThrough
      }
      return .moveRight

    case .left:
      if !isExpanded && clampedCell == 0 {
        return .passThrough
      }
      if isExpanded && clampedRow == 0 && clampedCell == 0 {
        return .collapse
      }
      return .moveLeft

    case .printable(let keyChar):
      if context.isSchemaKey(keyChar) {
        return .passThrough
      }
      if !isExpanded && context.isRecognizerInput(keyChar) {
        return .passThrough
      }
      guard let slot = SquirrelGridLayoutEngine.slotIndex(for: keyChar, selectKeys: context.selectKeys, maxSlots: context.maxColumns) else {
        return .passThrough
      }
      // While collapsed, if the visible slot matches librime's own current page slot 1-to-1,
      // let librime see the key first so recognizer / Lua processors / key_binder run before
      // librime's selector. Empty slots stay swallowed, and slots beyond librime's page_size or
      // beyond alternative_select_keys stay handled by the grid (librime's Selector does not fall
      // back to digits when select_keys is non-empty).
      if !isExpanded,
         slot < activeCells.count,
         slot < context.rimePageSize,
         context.selectKeys.isEmpty || slot < context.selectKeys.count,
         activeCells[slot].globalIndex == context.rimePageStart + slot {
        return .passThrough
      }
      return selectResult(forSlot: slot, in: activeCells)

    case .keypadDigit(let digit):
      // librime's selector takes keypad digits as 1-9 and 0 whatever the select keys are,
      // while librime's recognizer ignores XK_KP_* keys.
      let slot = (digit + 9) % 10
      guard slot < context.maxColumns else { return .passThrough }
      if !isExpanded,
         slot < activeCells.count,
         slot < context.rimePageSize,
         activeCells[slot].globalIndex == context.rimePageStart + slot {
        return .passThrough
      }
      return selectResult(forSlot: slot, in: activeCells)

    case .other:
      return .passThrough
    }
  }
}

private extension SquirrelGridState {
  // A select key for a slot the active row does not fill is swallowed; librime would otherwise
  // resolve it against its own page, which does not match the labels the grid shows.
  func selectResult(forSlot slot: Int, in cells: [SquirrelGridCell]) -> SquirrelGridKeyResult {
    slot < cells.count ? .selectCandidate(globalIndex: cells[slot].globalIndex) : .consumedNoChange
  }

  // The first cell anchors to the left edge: the center of a long first candidate sits above the
  // next row's second cell, so moving down would drift off the first column.
  static func columnAnchor(in row: SquirrelGridRow, cell index: Int) -> CGFloat {
    guard row.cells.indices.contains(index) else { return 0 }
    let cell = row.cells[index]
    return index == 0 ? cell.xOffset : cell.xOffset + cell.width / 2
  }
}
