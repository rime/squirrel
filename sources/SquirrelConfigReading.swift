//
//  SquirrelConfigReading.swift
//  Squirrel
//

import AppKit

// The read-only view of a config that SquirrelTheme loads from, so that a theme
// can be built in unit tests without a deployed Rime config.
protocol SquirrelConfigReading {
  func getBool(_ option: String) -> Bool?
  func getInt(_ option: String) -> Int?
  func getDouble(_ option: String) -> CGFloat?
  func getString(_ option: String) -> String?
  func getColor(_ option: String, inSpace colorSpace: SquirrelTheme.RimeColorSpace) -> NSColor?
}
