import XCTest
import AppKit

private final class MockSquirrelConfig: SquirrelConfigReading {
  var bools: [String: Bool] = [:]
  var ints: [String: Int] = [:]
  var doubles: [String: CGFloat] = [:]
  var strings: [String: String] = [:]
  var colors: [String: NSColor] = [:]

  func getBool(_ option: String) -> Bool? { bools[option] }
  func getInt(_ option: String) -> Int? { ints[option] }
  func getDouble(_ option: String) -> CGFloat? { doubles[option] }
  func getString(_ option: String) -> String? { strings[option] }
  func getColor(_ option: String, inSpace colorSpace: SquirrelTheme.RimeColorSpace) -> NSColor? { colors[option] }
}

final class SquirrelConfigAndThemeTests: XCTestCase {
  func testThemeLoadAppliesGridOverridesAndClamping() {
    let mock = MockSquirrelConfig()
    mock.strings["style/color_scheme"] = "custom"
    mock.bools["style/expandable_grid"] = true
    mock.ints["style/grid_visible_rows"] = 0 // should clamp to >= 1
    mock.ints["style/grid_max_columns"] = -3 // should clamp to >= 0
    mock.strings["preset_color_schemes/custom/grid_row_style"] = "border"
    mock.strings["preset_color_schemes/custom/grid_background_style"] = "solid"
    mock.ints["preset_color_schemes/custom/grid_visible_rows"] = 7
    mock.doubles["preset_color_schemes/custom/corner_radius"] = 8
    mock.colors["preset_color_schemes/custom/hilited_candidate_back_color"] = NSColor(srgbRed: 1, green: 0.48, blue: 0, alpha: 1)

    let theme = SquirrelTheme()
    theme.load(config: mock, dark: false)

    XCTAssertFalse(theme.native)
    XCTAssertTrue(theme.expandableGrid)
    XCTAssertEqual(theme.gridVisibleRows, 7)
    XCTAssertEqual(theme.gridMaxColumns, 0)
    XCTAssertEqual(theme.gridRowStyle, .border)
    XCTAssertEqual(theme.resolvedGridBackgroundStyle, .solid)
    XCTAssertEqual(theme.resolvedGridCornerRadius, 8)
  }

  func testThemeLoadSupportsGridPagingModeOverride() {
    let defaultTheme = SquirrelTheme()
    XCTAssertFalse(defaultTheme.expandableGrid)
    XCTAssertEqual(defaultTheme.gridPagingMode, .row)

    let globalPageMock = MockSquirrelConfig()
    globalPageMock.strings["style/color_scheme"] = "custom"
    globalPageMock.strings["style/grid_paging_mode"] = "page"
    let globalPageTheme = SquirrelTheme()
    globalPageTheme.load(config: globalPageMock, dark: false)
    XCTAssertEqual(globalPageTheme.gridPagingMode, .page)

    let schemeOverrideMock = MockSquirrelConfig()
    schemeOverrideMock.strings["style/color_scheme"] = "custom"
    schemeOverrideMock.strings["style/grid_paging_mode"] = "page"
    schemeOverrideMock.strings["preset_color_schemes/custom/grid_paging_mode"] = "row"
    let schemeOverrideTheme = SquirrelTheme()
    schemeOverrideTheme.load(config: schemeOverrideMock, dark: false)
    XCTAssertEqual(schemeOverrideTheme.gridPagingMode, .row)
  }
}
