//
//  SquirrelGridState.swift
//  Squirrel
//

import AppKit

enum SquirrelGridKeyEvent: Equatable {
  case down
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
  var maxColumns = 1
  var visibleRows = 1
  var pagingMode: SquirrelTheme.GridPagingMode = .row

  // Keys the schema spells with must reach librime untouched, even when they look like select
  // or paging keys: bopomofo, for example, spells with digits and "-".
  func isSchemaKey(_ keyChar: String) -> Bool {
    isChordTyping || (!keyChar.isEmpty && spellerAlphabet.contains(keyChar))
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
    let cell = rows[pos.row].cells[pos.cell]
    preferredCenterX = cell.xOffset + cell.width / 2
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
      let curCell = rows[activeRow].cells[activeCellIndex]
      preferredCenterX = curCell.xOffset + curCell.width / 2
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
      let nextCell = curRow.cells[activeCellIndex]
      preferredCenterX = nextCell.xOffset + nextCell.width / 2
      return true
    } else if activeRow + 1 < rows.count {
      activeRow += 1
      activeCellIndex = 0
      let nextCell = rows[activeRow].cells[0]
      preferredCenterX = nextCell.xOffset + nextCell.width / 2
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
      let prevCell = rows[activeRow].cells[activeCellIndex]
      preferredCenterX = prevCell.xOffset + prevCell.width / 2
      return true
    } else if activeRow > 0 {
      activeRow -= 1
      let prevRow = rows[activeRow]
      activeCellIndex = max(0, prevRow.cells.count - 1)
      let prevCell = prevRow.cells[activeCellIndex]
      preferredCenterX = prevCell.xOffset + prevCell.width / 2
      updateViewport(totalRows: rows.count, visibleRows: visibleRows, topMargin: topMargin, bottomMargin: bottomMargin)
      return true
    }
    return false
  }

  // Decides what a key press does to the grid. Anything that is not a grid action is passed
  // through, so that librime keeps handling the key according to the schema.
  // swiftlint:disable:next cyclomatic_complexity
  func interpretKey(_ key: SquirrelGridKeyEvent, context: SquirrelGridKeyContext) -> SquirrelGridKeyResult {
    guard !candidates.isEmpty else { return .passThrough }
    guard context.eventModifiers.intersection([.command, .option, .control, .shift]).isEmpty else {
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
      if context.isSchemaKey("=") {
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
      guard let slot = SquirrelGridLayoutEngine.slotIndex(for: keyChar, selectKeys: context.selectKeys, maxSlots: context.maxColumns) else {
        return .passThrough
      }
      return selectResult(forSlot: slot, in: activeCells)

    case .keypadDigit(let digit):
      // librime's selector takes keypad digits as 1-9 and 0 whatever the select keys are.
      let slot = (digit + 9) % 10
      guard slot < context.maxColumns else { return .passThrough }
      return selectResult(forSlot: slot, in: activeCells)

    case .other:
      return .passThrough
    }
  }

  // A select key for a slot the active row does not fill is swallowed; librime would otherwise
  // resolve it against its own page, which does not match the labels the grid shows.
  private func selectResult(forSlot slot: Int, in cells: [SquirrelGridCell]) -> SquirrelGridKeyResult {
    slot < cells.count ? .selectCandidate(globalIndex: cells[slot].globalIndex) : .consumedNoChange
  }
}
