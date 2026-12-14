import PDFKit
import ReaderCore
import UIKit
import XCTest

@testable import PDFMathReader

@MainActor
final class ReaderDocumentOpenModeTests: XCTestCase {
  private func coordinator(_ mode: ReaderDocumentOpenMode = .original) throws -> ReaderTranslationCoordinator {
    let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 500)).pdfData { renderer in
      renderer.beginPage()
      ("A scientific paragraph." as NSString).draw(at: CGPoint(x: 30, y: 40))
    }
    var preferences = ReaderPreferences()
    preferences.documentOpenMode = mode
    // An invalid base URL prevents requests even if the simulator has a saved key.
    preferences.translationService = .openAICompatible
    preferences.openAIBaseURL = "http://["
    return ReaderTranslationCoordinator(document: try XCTUnwrap(PDFDocument(data: data)),
      documentID: UUID().uuidString, preferences: preferences, sourceData: data)
  }

  func testDefaultDoesNotConfigureOrScheduleUntilExplicitlyEnabled() async throws {
    let reader = try coordinator()
    reader.updateViewport(currentPageIndex: 0, visiblePageIndices: [0])
    try await Task.sleep(for: .milliseconds(250))
    XCTAssertFalse(reader.translationEnabled)
    XCTAssertFalse(reader.showTranslations)
    XCTAssertNil(reader.appleTranslationLanguages)
    XCTAssertTrue(reader.debugPipelineStatus.contains("pipeline not ready"))
    reader.toggleTranslations()
    XCTAssertTrue(reader.translationEnabled)
    XCTAssertTrue(reader.showTranslations)
    reader.toggleTranslations()
    XCTAssertTrue(reader.translationEnabled)
    XCTAssertFalse(reader.showTranslations)
  }

  func testCompareRequestStartsWorkWithoutShowingReaderOverlay() async throws {
    let reader = try coordinator()
    XCTAssertEqual(reader.comparePageContent(at: 0).status, .idle)
    reader.requestCompareTranslation(currentPageIndex: 0, visiblePageIndices: [0])
    XCTAssertTrue(reader.translationEnabled)
    XCTAssertFalse(reader.showTranslations)
    // The pipeline is created asynchronously. Until then the shown page waits
    // in the queue, and the invalid provider must surface as a page failure
    // or a configuration error instead of staying queued forever.
    XCTAssertEqual(reader.comparePageContent(at: 0).status, .queued)
    var status = reader.comparePageContent(at: 0).status
    for _ in 0..<100 {
      if case .failed = status { break }
      try await Task.sleep(for: .milliseconds(50))
      status = reader.comparePageContent(at: 0).status
    }
    guard case .failed = status else {
      return XCTFail("Expected a visible failure, got \(status)")
    }
    XCTAssertFalse(reader.showTranslations)
    XCTAssertEqual(reader.comparePageContent(at: 5).status, .idle)
    reader.retryTranslation(at: 0)
    XCTAssertNotEqual(reader.comparePageContent(at: 0).status, .idle)
  }

  func testOpenModesSeparateWorkFromVisibilityAndSettingsDoNotResetSessionToggle() throws {
    let background = try coordinator(.originalWithBackgroundTranslation)
    XCTAssertTrue(background.translationEnabled)
    XCTAssertFalse(background.showTranslations)
    let translated = try coordinator(.translated)
    XCTAssertTrue(translated.translationEnabled)
    XCTAssertTrue(translated.showTranslations)
    translated.toggleTranslations()
    var preferences = ReaderPreferences()
    preferences.documentOpenMode = .translated
    preferences.theme = .dark
    translated.updatePreferences(preferences)
    XCTAssertFalse(translated.showTranslations)
    preferences.documentOpenMode = .original
    translated.updatePreferences(preferences)
    XCTAssertFalse(translated.translationEnabled)
    XCTAssertFalse(translated.showTranslations)
  }
}
