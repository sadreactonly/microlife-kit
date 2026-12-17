import XCTest

final class ProfileStoreTests: XCTestCase {
  @MainActor
  private func withStore(_ body: (ProfileStore, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("Test.store")
    try body(ProfileStore(url: url), url)
  }

  @MainActor
  func testEditAndSelectionSurviveRelaunch() async throws {
    try withStore { store, url in
      XCTAssertNil(store.selected)
      try store.create(name: "  Test A  ", color: "blue")
      let first = try XCTUnwrap(store.selected)
      let id = first.id
      XCTAssertEqual(first.name, "Test A")
      try store.create(name: "Test B", color: "teal")
      XCTAssertEqual(store.selected?.name, "Test B")
      try store.select(first)
      try store.update(first, name: "Test Z", color: "rose")
      let reopened = try ProfileStore(url: url)
      XCTAssertEqual(reopened.profiles.map(\.name), ["Test B", "Test Z"])
      XCTAssertEqual(reopened.selected?.id, id)
      XCTAssertEqual(reopened.selected?.name, "Test Z")
      XCTAssertEqual(reopened.selected?.color, "rose")
    }
  }

  @MainActor
  func testValidationPreservesSavedData() async throws {
    try withStore { store, url in
      try store.create(name: "Test A", color: "blue")
      for name in [" ", " test a ", String(repeating: "x", count: 41)] {
        XCTAssertThrowsError(try store.create(name: name, color: "rose"))
      }
      try store.create(name: "Test B", color: "teal")
      let second = try XCTUnwrap(store.selected)
      XCTAssertThrowsError(try store.update(second, name: "TEST A", color: "purple"))
      XCTAssertEqual(second.name, "Test B")
      XCTAssertEqual(try ProfileStore(url: url).profiles.count, 2)
    }
  }

  @MainActor
  func testDeletionAndEmptyStore() async throws {
    try withStore { store, url in
      for name in ["Alpha", "Beta", "Gamma"] {
        try store.create(name: name, color: "blue")
      }
      try store.delete(store.profiles[1])
      XCTAssertEqual(store.selected?.name, "Gamma")
      try store.delete(XCTUnwrap(store.selected))
      XCTAssertEqual(try ProfileStore(url: url).selected?.name, "Alpha")
      try store.delete(XCTUnwrap(store.selected))
      let empty = try ProfileStore(url: url)
      XCTAssertTrue(empty.profiles.isEmpty)
      XCTAssertNil(empty.selected)
      try empty.create(name: "New", color: "blue")
      XCTAssertEqual(empty.selected?.name, "New")
    }
  }
}
