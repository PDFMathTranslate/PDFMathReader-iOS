import Foundation
import PDFKit
import XCTest

@testable import PDFMathReader

@MainActor
final class ReaderTabsModelTests: XCTestCase {
  func testDragCloseReturnsToStartPageAndRetainsOtherTabs() throws {
    let fixture = try makeFixture(ids: ["first", "second"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()
    fixture.sessions.forEach { tabs.open($0, library: library) }
    let retained = try XCTUnwrap(tabs.tabs.first)

    tabs.close("second", showStartPage: true)

    XCTAssertNil(tabs.selectedTab)
    XCTAssertEqual(tabs.tabs.map(\.id), ["first"])
    tabs.open(fixture.sessions[0], library: library)
    XCTAssertTrue(tabs.selectedTab === retained)
  }

  func testOpeningDuplicateSelectsExistingTabWithoutAddingAnother() throws {
    let fixture = try makeFixture(ids: ["first", "second"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()

    tabs.open(fixture.sessions[0], library: library)
    tabs.open(fixture.sessions[1], library: library)
    let firstTab = try XCTUnwrap(tabs.tabs.first)

    tabs.open(fixture.sessions[0], library: library)

    XCTAssertEqual(tabs.tabs.map(\.id), ["first", "second"])
    XCTAssertEqual(tabs.selectedID, "first")
    XCTAssertTrue(tabs.selectedTab === firstTab)
  }

  func testClosingActiveTabSelectsNeighbor() throws {
    let fixture = try makeFixture(ids: ["first", "second", "third"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()

    fixture.sessions.forEach { tabs.open($0, library: library) }
    tabs.select("second")
    tabs.close("second")

    XCTAssertEqual(tabs.tabs.map(\.id), ["first", "third"])
    XCTAssertEqual(tabs.selectedID, "third")
  }

  func testClosingInactiveTabRetainsSelection() throws {
    let fixture = try makeFixture(ids: ["first", "second", "third"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()

    fixture.sessions.forEach { tabs.open($0, library: library) }
    tabs.select("third")
    tabs.close("first")

    XCTAssertEqual(tabs.tabs.map(\.id), ["second", "third"])
    XCTAssertEqual(tabs.selectedID, "third")
  }

  func testClosingLastTabClearsSelection() throws {
    let fixture = try makeFixture(ids: ["only"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()

    tabs.open(fixture.sessions[0], library: library)
    tabs.close("only")

    XCTAssertTrue(tabs.tabs.isEmpty)
    XCTAssertNil(tabs.selectedID)
    XCTAssertNil(tabs.selectedTab)
  }

  func testSelectingUnknownTabIsANoOp() throws {
    let fixture = try makeFixture(ids: ["first", "second"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()

    fixture.sessions.forEach { tabs.open($0, library: library) }
    tabs.select("first")
    let selectedTab = tabs.selectedTab

    tabs.select("missing")

    XCTAssertEqual(tabs.selectedID, "first")
    XCTAssertTrue(tabs.selectedTab === selectedTab)
  }

  func testTabModelIdentitySurvivesSwitching() throws {
    let fixture = try makeFixture(ids: ["first", "second"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()

    tabs.open(fixture.sessions[0], library: library)
    let firstTab = try XCTUnwrap(tabs.selectedTab)
    let firstModel = firstTab.model
    tabs.open(fixture.sessions[1], library: library)
    tabs.select("first")

    XCTAssertTrue(tabs.selectedTab === firstTab)
    XCTAssertTrue(tabs.selectedTab?.model === firstModel)
  }

  func testClosedTabsReopenInReverseOrderAcrossWorkspaces() async throws {
    let fixture = try makeFixture(ids: ["first", "second"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let history = library.closedTabHistory
    let original = ReaderTabsModel(closedHistory: history)
    let destination = ReaderTabsModel(closedHistory: history)
    let first = try await openFixture(fixture.sessions[0].url, in: original, library: library)
    let second = try await openFixture(fixture.sessions[1].url, in: original, library: library)

    XCTAssertFalse(history.canReopen)
    original.close(first.id)
    original.close(second.id)
    XCTAssertTrue(history.canReopen)

    await destination.reopenClosedTab(library: library)
    XCTAssertEqual(destination.selectedID, second.id)
    XCTAssertTrue(history.canReopen)

    await destination.reopenClosedTab(library: library)
    XCTAssertEqual(destination.tabs.map(\.id), [second.id, first.id])
    XCTAssertEqual(destination.selectedID, first.id)
    XCTAssertFalse(history.canReopen)
  }

  func testClosingMoreThanTwentyTabsDropsTheOldest() async throws {
    let fixture = try makeFixture(ids: (0...20).map { "tab-\($0)" })
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let history = library.closedTabHistory
    let tabs = ReaderTabsModel(closedHistory: history)
    var ids: [String] = []
    for fixtureSession in fixture.sessions {
      let session = try await openFixture(fixtureSession.url, in: tabs, library: library)
      ids.append(session.id)
      tabs.close(session.id)
    }

    for id in ids.dropFirst().reversed() {
      await tabs.reopenClosedTab(library: library)
      XCTAssertEqual(tabs.selectedID, id)
    }

    XCTAssertFalse(history.canReopen)
    XCTAssertEqual(tabs.tabs.map(\.id), Array(ids.dropFirst().reversed()))
  }

  func testReopeningDuplicateSelectsExistingTab() async throws {
    let fixture = try makeFixture(ids: ["first", "second"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let history = library.closedTabHistory
    let tabs = ReaderTabsModel(closedHistory: history)
    let first = fixture.sessions[0]
    tabs.open(first, library: library)
    tabs.close(first.id)
    tabs.open(first, library: library)
    let existing = try XCTUnwrap(tabs.selectedTab)
    tabs.open(fixture.sessions[1], library: library)

    await tabs.reopenClosedTab(library: library)

    XCTAssertTrue(tabs.selectedTab === existing)
    XCTAssertEqual(tabs.tabs.map(\.id), ["first", "second"])
    XCTAssertFalse(history.canReopen)
  }

  func testReopeningSkipsAnUnavailableFile() async throws {
    let fixture = try makeFixture(ids: ["first", "second"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let history = library.closedTabHistory
    let tabs = ReaderTabsModel(closedHistory: history)
    let first = try await openFixture(fixture.sessions[0].url, in: tabs, library: library)
    let second = try await openFixture(fixture.sessions[1].url, in: tabs, library: library)
    tabs.close(first.id)
    tabs.close(second.id)
    try FileManager.default.removeItem(at: second.url)

    await tabs.reopenClosedTab(library: library)

    XCTAssertEqual(tabs.tabs.map(\.id), [first.id])
    XCTAssertEqual(tabs.selectedID, first.id)
    XCTAssertFalse(history.canReopen)
    XCTAssertNil(library.lastError)
  }

  func testSelectingAdjacentTabsWrapsBothWays() throws {
    let fixture = try makeFixture(ids: ["first", "second", "third"])
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = LibraryModel(directory: fixture.libraryDirectory)
    let tabs = ReaderTabsModel()
    fixture.sessions.forEach { tabs.open($0, library: library) }

    tabs.selectAdjacentTab(movingForward: true)
    XCTAssertEqual(tabs.selectedID, "first")
    tabs.selectAdjacentTab(movingForward: false)
    XCTAssertEqual(tabs.selectedID, "third")
    tabs.selectAdjacentTab(movingForward: false)
    XCTAssertEqual(tabs.selectedID, "second")
  }

  private func openFixture(
    _ url: URL, in tabs: ReaderTabsModel, library: LibraryModel
  ) async throws -> DocumentSession {
    let result = await library.makeSession(for: url)
    let session = try XCTUnwrap(result)
    tabs.open(session, library: library)
    return session
  }

  private func makeFixture(ids: [String]) throws -> (
    root: URL,
    libraryDirectory: URL,
    sessions: [DocumentSession]
  ) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("PDFMathReader-ReaderTabsModelTests", isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

    let sessions = try ids.enumerated().map { index, id -> DocumentSession in
      let document = PDFDocument()
      let page = PDFPage()
      page.setBounds(CGRect(x: 0, y: 0, width: 200 + index, height: 300), for: .mediaBox)
      document.insert(page, at: 0)
      let url = root.appendingPathComponent("\(id).pdf")
      try XCTUnwrap(document.dataRepresentation()).write(to: url)
      return DocumentSession(
        id: id,
        title: "\(id).pdf",
        url: url,
        access: SecurityScopedAccess(url: url)
      )
    }

    return (
      root: root,
      libraryDirectory: root.appendingPathComponent("Library", isDirectory: true),
      sessions: sessions
    )
  }
}
