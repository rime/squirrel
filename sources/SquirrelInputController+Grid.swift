//
//  SquirrelInputController+Grid.swift
//  Squirrel
//

import InputMethodKit

extension SquirrelInputController {
  func selectGridCandidate(globalIndex: Int) -> Bool {
    guard session != 0 else { return false }
    let success = rimeAPI.select_candidate(session, globalIndex)
    if success {
      gridState.endComposition()
      rimeUpdate()
    }
    return success
  }

  func toggleGridExpanded() {
    guard let panel = NSApp.squirrelAppDelegate.panel,
          panel.isExpandableGridEnabled,
          !gridState.candidates.isEmpty else { return }
    let currentGlobalIndex = gridState.currentGlobalIndex()
    if gridState.isExpanded {
      gridState.isExpanded = false
      gridState.packedRows = nil
      let collapsedPacked = ensurePackedRows(panel: panel)
      gridState.collapsePreserving(globalIndex: currentGlobalIndex, collapsedRows: collapsedPacked.allRows)
      syncGridHighlightAndRefresh(panel: panel)
    } else {
      expandGridPreservingSelection(panel: panel, maxCols: effectiveGridMaxColumns(panel))
      syncGridHighlightAndRefresh(panel: panel)
    }
  }

  func scrollGrid(rows delta: Int) {
    guard let panel = NSApp.squirrelAppDelegate.panel,
          panel.isExpandableGridEnabled,
          !gridState.candidates.isEmpty,
          delta != 0 else { return }
    let maxCols = effectiveGridMaxColumns(panel)
    let wasCollapsed = !gridState.isExpanded
    if !gridState.isExpanded {
      let initialPacked = ensurePackedRows(panel: panel)
      guard delta > 0 else { return }
      guard gridState.hasMore || initialPacked.hasHiddenCollapsedCandidates else { return }
      expandGridPreservingSelection(panel: panel, maxCols: maxCols)
    }
    if delta > 0 {
      ensureRowsLoaded(throughRow: gridState.activeRow + delta + panel.gridVisibleRowsConfig + 3, maxCols: maxCols, panel: panel)
    }
    let packed = ensurePackedRows(panel: panel)
    let moved = gridState.applyVerticalMove(
      rowDelta: delta,
      rows: packed.allRows,
      visibleRows: panel.gridVisibleRowsConfig,
      topMargin: panel.gridTopMarginConfig,
      bottomMargin: panel.gridBottomMarginConfig
    )
    if moved || wasCollapsed {
      syncGridHighlightAndRefresh(panel: panel)
    }
  }

  func setGridHover(globalIndex: Int?) {
    guard gridState.hoveredGlobalIndex != globalIndex else { return }
    gridState.hoveredGlobalIndex = globalIndex
    if let panel = NSApp.squirrelAppDelegate.panel, panel.view.gridLayout != nil {
      panel.updateGridHover(globalIndex: globalIndex)
    }
  }

  // Remembers which keys the schema spells with, so that handleGridKey leaves them to librime.
  func loadGridSchemaKeys() {
    let schema = SquirrelConfig()
    _ = schema.open(schemaID: schemaId, baseConfig: nil)
    gridState.spellerAlphabet = schema.getString("speller/alphabet") ?? ""
    gridState.recognizerPatterns = schema.getStringMap("recognizer/patterns").values.compactMap { pattern in
      guard !pattern.isEmpty else { return nil }
      return try? NSRegularExpression(pattern: pattern)
    }
    schema.close()
  }

  // swiftlint:disable:next function_parameter_count
  func syncGridFromRimeContext(
    panel: SquirrelPanel,
    ctx: RimeContext_stdbool,
    preedit: String,
    selRange: NSRange,
    caretPos: Int,
    candidates: [String],
    comments: [String],
    labels: [String]
  ) {
    let rawInput = rimeAPI.get_input(session).map { String(cString: $0) } ?? ""
    let compositionKey = "\(rawInput)\u{0}\(ctx.composition.cursor_pos)\u{0}\(preedit)\u{0}\(schemaId)"
    let pageSize = max(1, Int(ctx.menu.page_size))
    let page = max(0, Int(ctx.menu.page_no))
    let pageStart = page * pageSize
    let pageCandidates = (0..<candidates.count).map { idx in
      SquirrelGridCandidate(globalIndex: pageStart + idx, text: candidates[idx], comment: comments[idx])
    }

    if compositionKey != gridState.compositionKey {
      gridState.reset()
      gridState.compositionKey = compositionKey
    } else if !gridState.candidatesMatchCurrentPage(pageCandidates, pageStart: pageStart, isLastPage: ctx.menu.is_last_page) {
      gridState.invalidateCandidates(preservingExpanded: gridState.isExpanded)
    }

    // Reserved comment marks index into librime's current page, grid cells into the whole list.
    gridState.commentMarks = specialCommentIndices.mapValues { marks in Set(marks.map { pageStart + $0 }) }
    gridState.rimePageStart = pageStart
    gridState.rimePageSize = pageSize
    gridState.selectLabels = labels
    gridState.selectKeys = ctx.menu.select_keys.map { String(cString: $0) } ?? ""
    gridState.panelPreedit = inlinePreedit ? "" : preedit
    gridState.panelSelRange = selRange
    gridState.panelCaretPos = caretPos

    let rimeGlobalHighlight = pageStart + Int(ctx.menu.highlighted_candidate_index)
    let maxCols = effectiveGridMaxColumns(panel)
    let targetCount = gridState.isExpanded
      ? max(gridState.candidates.count, (gridState.viewportTopRow + panel.gridVisibleRowsConfig + 4) * maxCols, rimeGlobalHighlight + 1)
      : max(gridState.candidates.count, maxCols + 2, rimeGlobalHighlight + 1)
    fetchGridCandidates(minCount: targetCount)

    var packed = ensurePackedRows(panel: panel)
    if gridState.currentGlobalIndex() != rimeGlobalHighlight {
      let selected = gridState.selectCandidate(
        globalIndex: rimeGlobalHighlight,
        in: packed.allRows,
        visibleRows: panel.gridVisibleRowsConfig,
        topMargin: panel.gridTopMarginConfig,
        bottomMargin: panel.gridBottomMarginConfig
      )
      if !selected && !gridState.isExpanded && rimeGlobalHighlight < gridState.candidates.count {
        gridState.isExpanded = true
        gridState.packedRows = nil
        packed = ensurePackedRows(panel: panel)
        gridState.selectCandidate(
          globalIndex: rimeGlobalHighlight,
          in: packed.allRows,
          visibleRows: panel.gridVisibleRowsConfig,
          topMargin: panel.gridTopMarginConfig,
          bottomMargin: panel.gridBottomMarginConfig
        )
      }
    }

    let layout = panel.buildGridLayout(packed: packed, state: gridState)
    presentGridLayout(layout, panel: panel)
  }

  // swiftlint:disable:next cyclomatic_complexity
  func handleGridKey(_ rimeKeycode: UInt32, eventModifiers: NSEvent.ModifierFlags) -> Bool {
    guard let panel = NSApp.squirrelAppDelegate.panel,
          panel.isExpandableGridEnabled,
          !gridState.candidates.isEmpty else {
      return false
    }
    let maxCols = effectiveGridMaxColumns(panel)
    _ = ensurePackedRows(panel: panel)
    if gridState.currentLayout == nil, let packed = gridState.packedRows {
      gridState.currentLayout = panel.buildGridLayout(packed: packed, state: gridState)
    }

    let rawInput = rimeAPI.get_input(session).map { String(cString: $0) } ?? ""
    let caretPos = rimeAPI.get_caret_pos(session)
    let context = SquirrelGridKeyContext(
      eventModifiers: eventModifiers,
      isCaretInsidePreedit: caretPos < rawInput.utf8.count,
      isChordTyping: rimeAPI.get_option(session, "_chord_typing"),
      spellerAlphabet: gridState.spellerAlphabet,
      selectKeys: gridState.selectKeys,
      rawInput: rawInput,
      caretByteOffset: caretPos,
      recognizerPatterns: gridState.recognizerPatterns,
      rimePageStart: gridState.rimePageStart,
      rimePageSize: gridState.rimePageSize,
      maxColumns: maxCols,
      visibleRows: panel.gridVisibleRowsConfig,
      pagingMode: panel.gridPagingModeConfig
    )
    let action = gridState.interpretKey(mapGridKeyEvent(rimeKeycode), context: context)

    switch action {
    case .passThrough:
      return false
    case .consumedNoChange:
      return true
    case .selectCandidate(let globalIndex):
      return selectGridCandidate(globalIndex: globalIndex)
    case .expandAndMove(let targetRowDelta):
      var packed = expandGridPreservingSelection(panel: panel, maxCols: maxCols)
      if targetRowDelta > 0 {
        ensureRowsLoaded(throughRow: gridState.activeRow + targetRowDelta + panel.gridVisibleRowsConfig + 2, maxCols: maxCols, panel: panel)
        packed = ensurePackedRows(panel: panel)
      }
      _ = gridState.applyVerticalMove(
        rowDelta: targetRowDelta,
        rows: packed.allRows,
        visibleRows: panel.gridVisibleRowsConfig,
        topMargin: panel.gridTopMarginConfig,
        bottomMargin: panel.gridBottomMarginConfig
      )
      syncGridHighlightAndRefresh(panel: panel)
      return true
    case .moveVertical(let rowDelta):
      if rowDelta > 0 {
        ensureRowsLoaded(throughRow: gridState.activeRow + rowDelta + panel.gridVisibleRowsConfig + 2, maxCols: maxCols, panel: panel)
      }
      let packed = ensurePackedRows(panel: panel)
      if gridState.applyVerticalMove(
        rowDelta: rowDelta,
        rows: packed.allRows,
        visibleRows: panel.gridVisibleRowsConfig,
        topMargin: panel.gridTopMarginConfig,
        bottomMargin: panel.gridBottomMarginConfig
      ) {
        syncGridHighlightAndRefresh(panel: panel)
      }
      return true
    case .moveRight:
      return performGridRightMove(panel: panel, maxCols: maxCols)
    case .moveLeft:
      let packed = ensurePackedRows(panel: panel)
      if gridState.applyLeftMove(
        rows: packed.allRows,
        visibleRows: panel.gridVisibleRowsConfig,
        topMargin: panel.gridTopMarginConfig,
        bottomMargin: panel.gridBottomMarginConfig
      ) {
        syncGridHighlightAndRefresh(panel: panel)
      }
      return true
    case .collapse:
      let currentGlobal = gridState.currentGlobalIndex()
      gridState.isExpanded = false
      gridState.packedRows = nil
      let collapsedPacked = ensurePackedRows(panel: panel)
      gridState.collapsePreserving(globalIndex: currentGlobal, collapsedRows: collapsedPacked.allRows)
      syncGridHighlightAndRefresh(panel: panel)
      return true
    }
  }
}

private extension SquirrelInputController {
  static let gridSpecialKeyMap: [Int32: SquirrelGridKeyEvent] = [
    XK_Down: .down,
    XK_Up: .up,
    XK_Left: .left,
    XK_Right: .right,
    XK_Page_Down: .pageDown,
    XK_Page_Up: .pageUp,
    XK_equal: .equal,
    XK_minus: .minus,
    // Space confirms the highlighted candidate in librime, and the grid keeps librime's highlight
    // in sync, so it is never a grid key. Schemas are free to give it another meaning.
    XK_space: .other
  ]

  func mapGridKeyEvent(_ rimeKeycode: UInt32) -> SquirrelGridKeyEvent {
    let keycode = Int32(rimeKeycode)
    if let mapped = Self.gridSpecialKeyMap[keycode] {
      return mapped
    }
    if (XK_KP_0...XK_KP_9).contains(keycode) {
      return .keypadDigit(Int(keycode - XK_KP_0))
    }
    if rimeKeycode >= 0x20 && rimeKeycode <= 0x7e, let scalar = UnicodeScalar(rimeKeycode) {
      return .printable(String(scalar))
    }
    return .other
  }

  @discardableResult
  func expandGridPreservingSelection(panel: SquirrelPanel, maxCols: Int) -> SquirrelGridPackedRows {
    let currentGlobalIndex = gridState.currentGlobalIndex()
    gridState.isExpanded = true
    gridState.packedRows = nil
    gridState.currentLayout = nil
    fetchGridCandidates(minCount: max(gridState.candidates.count, (panel.gridVisibleRowsConfig + 4) * maxCols))
    let packed = ensurePackedRows(panel: panel)
    if let target = currentGlobalIndex {
      gridState.selectCandidate(
        globalIndex: target,
        in: packed.allRows,
        visibleRows: panel.gridVisibleRowsConfig,
        topMargin: panel.gridTopMarginConfig,
        bottomMargin: panel.gridBottomMarginConfig
      )
    }
    return packed
  }

  func performGridRightMove(panel: SquirrelPanel, maxCols: Int) -> Bool {
    var packed = ensurePackedRows(panel: panel)
    gridState.clampSelection(to: packed.allRows)
    let curRow = packed.allRows[gridState.activeRow]
    if gridState.activeCellIndex + 1 < curRow.cells.count {
      _ = gridState.applyRightMove(
        rows: packed.allRows,
        visibleRows: panel.gridVisibleRowsConfig,
        topMargin: panel.gridTopMarginConfig,
        bottomMargin: panel.gridBottomMarginConfig
      )
      syncGridHighlightAndRefresh(panel: panel)
      return true
    }
    let nextGlobalIndex = curRow.cells[gridState.activeCellIndex].globalIndex + 1
    if !gridState.isExpanded {
      guard gridState.canExpand() else { return true }
      gridState.isExpanded = true
      gridState.packedRows = nil
    }
    ensureRowsLoaded(throughRow: gridState.activeRow + panel.gridVisibleRowsConfig + 2, maxCols: maxCols, panel: panel)
    packed = ensurePackedRows(panel: panel)
    if gridState.selectCandidate(
      globalIndex: nextGlobalIndex,
      in: packed.allRows,
      visibleRows: panel.gridVisibleRowsConfig,
      topMargin: panel.gridTopMarginConfig,
      bottomMargin: panel.gridBottomMarginConfig
    ) {
      syncGridHighlightAndRefresh(panel: panel)
    } else if gridState.applyRightMove(
      rows: packed.allRows,
      visibleRows: panel.gridVisibleRowsConfig,
      topMargin: panel.gridTopMarginConfig,
      bottomMargin: panel.gridBottomMarginConfig
    ) {
      syncGridHighlightAndRefresh(panel: panel)
    }
    return true
  }

  func effectiveGridMaxColumns(_ panel: SquirrelPanel) -> Int {
    panel.gridMaxColumnsConfig > 0 ? panel.gridMaxColumnsConfig : max(1, gridState.rimePageSize)
  }

  func fetchGridCandidates(minCount: Int) {
    guard session != 0 else { return }
    if gridState.candidates.count >= minCount {
      return
    }
    var iterator = RimeCandidateListIterator()
    guard rimeAPI.candidate_list_from_index(session, &iterator, Int32(gridState.candidates.count)) else {
      gridState.hasMore = false
      return
    }
    defer { rimeAPI.candidate_list_end(&iterator) }

    var more = false
    while rimeAPI.candidate_list_next(&iterator) {
      let text = iterator.candidate.text.map { String(cString: $0) } ?? ""
      let comment = iterator.candidate.comment.map { String(cString: $0) } ?? ""
      gridState.candidates.append(SquirrelGridCandidate(
        globalIndex: Int(iterator.index),
        text: text,
        comment: comment
      ))
      if gridState.candidates.count >= minCount {
        more = rimeAPI.candidate_list_next(&iterator)
        break
      }
    }
    gridState.hasMore = more
    gridState.packedRows = nil
  }

  func ensureRowsLoaded(throughRow targetRow: Int, maxCols: Int, panel: SquirrelPanel) {
    guard gridState.hasMore else { return }
    var safety = 0
    while gridState.hasMore && safety < 8 {
      let packed = ensurePackedRows(panel: panel)
      if packed.allRows.count > targetRow {
        break
      }
      let nextBatch = max(gridState.candidates.count + maxCols * 4, (targetRow + 4) * maxCols)
      fetchGridCandidates(minCount: nextBatch)
      safety += 1
    }
  }

  @discardableResult
  func ensurePackedRows(panel: SquirrelPanel) -> SquirrelGridPackedRows {
    let maxCols = effectiveGridMaxColumns(panel)
    let signature = panel.gridMeasureSignature(selectLabels: gridState.selectLabels)
    if gridState.measureSignature != signature {
      gridState.measureSignature = signature
      gridState.cellWidthCache = [:]
      gridState.packedRows = nil
      gridState.currentLayout = nil
    }
    if let cached = gridState.packedRows,
       cached.candidateCount == gridState.candidates.count,
       cached.isExpanded == gridState.isExpanded,
       cached.maxColumns == maxCols,
       cached.expandedColumns == panel.gridExpandedColumnsConfig {
      return cached
    }
    let packed = panel.packGridRows(state: &gridState, maxColumns: maxCols)
    gridState.packedRows = packed
    return packed
  }

  func presentGridLayout(_ layout: SquirrelGridLayout, panel: SquirrelPanel) {
    guard let client = client else { return }
    gridState.currentLayout = layout
    var inputPos = NSRect()
    client.attributes(forCharacterIndex: 0, lineHeightRectangle: &inputPos)
    panel.position = inputPos
    panel.inputController = self
    panel.updateGrid(layout, preedit: gridState.panelPreedit, selRange: gridState.panelSelRange, caretPos: gridState.panelCaretPos)
  }

  func syncGridHighlightAndRefresh(panel: SquirrelPanel) {
    let packed = ensurePackedRows(panel: panel)
    let layout = panel.buildGridLayout(packed: packed, state: gridState)
    guard !layout.allRows.isEmpty else { return }
    let row = layout.allRows[layout.activeRow]
    guard !row.cells.isEmpty else { return }
    let cell = row.cells[layout.activeCellIndexInRow]
    gridState.activeRow = layout.activeRow
    gridState.activeCellIndex = layout.activeCellIndexInRow
    if rimeAPI.highlight_candidate(session, cell.globalIndex) {
      let pageSize = max(1, gridState.rimePageSize)
      gridState.rimePageStart = (cell.globalIndex / pageSize) * pageSize
    }
    updateInlineCandidate()
    presentGridLayout(layout, panel: panel)
  }
}
