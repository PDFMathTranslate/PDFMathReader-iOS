import UIKit
import XCTest

@testable import PDFMathReader

final class ReaderCompareViewTests: XCTestCase {
  @MainActor
  func testUpdatingReplacementKeepsOriginalAndUsesNewRasterForLargerSize() async throws {
    let sourceURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
    try pdf(fill: .red).write(to: sourceURL)
    defer { try? FileManager.default.removeItem(at: sourceURL) }
    let firstTranslation = pdf(fill: .blue)
    let secondTranslation = pdf(fill: .green)
    let size = CGSize(width: 160, height: 240)
    let largerSize = CGSize(width: 224, height: 336)
    let cache = ReaderCompareThumbnailCache(sourceURL: sourceURL)

    let originalResult = await cache.originalImage(at: 0, size: size)
    let original = try XCTUnwrap(originalResult)
    let firstResult = await cache.replacementImage(firstTranslation, at: 0, size: size)
    let first = try XCTUnwrap(firstResult)
    let unchanged = await cache.replacementImage(firstTranslation, at: 0, size: size)
    XCTAssertTrue(unchanged === first)

    let secondResult = await cache.replacementImage(secondTranslation, at: 0, size: size)
    let second = try XCTUnwrap(secondResult)
    XCTAssertNotEqual(second.pngData(), first.pngData())
    let cachedOriginal = await cache.originalImage(at: 0, size: size)
    XCTAssertTrue(cachedOriginal === original)

    let largerResult = await cache.replacementImage(secondTranslation, at: 0, size: largerSize)
    let larger = try XCTUnwrap(largerResult)
    XCTAssertGreaterThan(larger.size.width, second.size.width)
    let cachedLarger = await cache.replacementImage(secondTranslation, at: 0, size: largerSize)
    XCTAssertTrue(cachedLarger === larger)
    let removed = await cache.replacementImage(nil, at: 0, size: largerSize)
    XCTAssertNil(removed)
    let invalid = await cache.replacementImage(Data([0]), at: 0, size: largerSize)
    XCTAssertNil(invalid)
  }

  @MainActor
  private func pdf(fill: UIColor) -> Data {
    let bounds = CGRect(x: 0, y: 0, width: 160, height: 240)
    return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
      context.beginPage()
      context.cgContext.setFillColor(fill.cgColor)
      context.cgContext.fill(bounds)
    }
  }
}
