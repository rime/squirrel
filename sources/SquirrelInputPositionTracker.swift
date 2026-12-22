//
//  SquirrelInputPositionTracker.swift
//  Squirrel
//

import AppKit

// Some clients keep reporting the cursor rectangle they had when the composition started, even
// after their window has been dragged elsewhere. The tracker remembers which window the rectangle
// was in and moves the rectangle along with that window.
struct SquirrelInputPositionTracker {
  struct Anchor: Equatable {
    let attr0: NSRect
    let windowID: CGWindowID
    let quartzTopLeft: CGPoint
    let bundleID: String
  }

  struct WindowEntry {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let bounds: CGRect
    let layer: Int
    let alpha: Double
  }

  private(set) var anchor: Anchor?
  private var failedLookup: (attr0: NSRect, bundleID: String)?

  mutating func reset() {
    anchor = nil
    failedLookup = nil
  }

  static func selectHostWindow(
    from entries: [WindowEntry],
    targetPIDs: Set<pid_t>,
    caretQuartzPoint: CGPoint
  ) -> (windowID: CGWindowID, quartzTopLeft: CGPoint)? {
    var fallbackMatch: (windowID: CGWindowID, quartzTopLeft: CGPoint)?
    for entry in entries {
      guard targetPIDs.contains(entry.ownerPID),
            entry.alpha > 0.01,
            entry.layer >= 0,
            entry.bounds.width > 50,
            entry.bounds.height > 50,
            entry.bounds.insetBy(dx: -12, dy: -12).contains(caretQuartzPoint) else {
        continue
      }
      let candidate = (windowID: entry.windowID, quartzTopLeft: entry.bounds.origin)
      if entry.layer <= 25 {
        return candidate
      }
      if fallbackMatch == nil {
        fallbackMatch = candidate
      }
    }
    return fallbackMatch
  }

  mutating func resolve(
    rawAttr0: NSRect,
    bundleID: String,
    hasActiveComposition: Bool,
    findWindowAtAttr0: () -> (windowID: CGWindowID, quartzTopLeft: CGPoint)?,
    lookupWindowTopLeft: (CGWindowID) -> CGPoint?
  ) -> NSRect {
    guard hasActiveComposition,
          !rawAttr0.isNull, !rawAttr0.isInfinite,
          rawAttr0.origin.x.isFinite, rawAttr0.origin.y.isFinite,
          rawAttr0 != .zero else {
      anchor = nil
      failedLookup = nil
      return rawAttr0
    }

    if let existing = anchor, existing.bundleID == bundleID, existing.attr0 == rawAttr0 {
      if let currentTopLeft = lookupWindowTopLeft(existing.windowID) {
        let deltaX = currentTopLeft.x - existing.quartzTopLeft.x
        let deltaY = -(currentTopLeft.y - existing.quartzTopLeft.y)
        if deltaX.isFinite, deltaY.isFinite, abs(deltaX) > 0.5 || abs(deltaY) > 0.5 {
          return rawAttr0.offsetBy(dx: deltaX, dy: deltaY)
        }
        return rawAttr0
      } else {
        anchor = nil
        failedLookup = (rawAttr0, bundleID)
        return rawAttr0
      }
    }

    if let failed = failedLookup, failed.bundleID == bundleID, failed.attr0 == rawAttr0 {
      return rawAttr0
    }

    if let hostWin = findWindowAtAttr0() {
      anchor = Anchor(
        attr0: rawAttr0,
        windowID: hostWin.windowID,
        quartzTopLeft: hostWin.quartzTopLeft,
        bundleID: bundleID
      )
      failedLookup = nil
    } else {
      anchor = nil
      failedLookup = (rawAttr0, bundleID)
    }
    return rawAttr0
  }
}

// Window server lookups, kept apart from the pure logic above.
extension SquirrelInputPositionTracker {
  static func findHostWindow(
    containingAppKitRect rect: NSRect,
    bundleID: String
  ) -> (windowID: CGWindowID, quartzTopLeft: CGPoint)? {
    guard let windowList = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements],
      kCGNullWindowID
    ) as? [[String: Any]] else {
      return nil
    }

    let selfPID = ProcessInfo.processInfo.processIdentifier
    var targetPIDs = Set<pid_t>()
    if let frontApp = NSWorkspace.shared.frontmostApplication,
       frontApp.processIdentifier != selfPID,
       bundleID.isEmpty || frontApp.bundleIdentifier == bundleID {
      targetPIDs.insert(frontApp.processIdentifier)
    }
    if !bundleID.isEmpty {
      for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
      where app.processIdentifier != selfPID {
        targetPIDs.insert(app.processIdentifier)
      }
    }
    guard !targetPIDs.isEmpty else { return nil }

    let primaryHeight = (NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first)?.frame.height ?? 0
    guard primaryHeight > 0 else { return nil }
    let caretQuartzPoint = CGPoint(x: rect.midX, y: primaryHeight - rect.midY)

    let entries: [WindowEntry] = windowList.compactMap { info in
      guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
            let winNum = info[kCGWindowNumber as String] as? UInt32,
            let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
            let qRect = CGRect(dictionaryRepresentation: boundsDict) else {
        return nil
      }
      let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
      let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
      return WindowEntry(
        windowID: CGWindowID(winNum),
        ownerPID: ownerPID,
        bounds: qRect,
        layer: layer,
        alpha: alpha
      )
    }
    return selectHostWindow(
      from: entries,
      targetPIDs: targetPIDs,
      caretQuartzPoint: caretQuartzPoint
    )
  }

  static func windowQuartzTopLeft(windowID: CGWindowID) -> CGPoint? {
    guard let windowList = CGWindowListCopyWindowInfo(
      [.optionIncludingWindow],
      windowID
    ) as? [[String: Any]],
          let info = windowList.first,
          let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
          let qRect = CGRect(dictionaryRepresentation: boundsDict) else {
      return nil
    }
    return qRect.origin
  }
}
