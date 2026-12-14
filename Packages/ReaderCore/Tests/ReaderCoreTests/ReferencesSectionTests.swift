import Foundation
import Testing

@testable import ReaderCore

/// Ports the desktop app's `tests/server/references-section.test.mjs`.
struct ReferencesSectionTests {
  private func paragraph(
    _ id: Int,
    _ text: String,
    _ x: Double,
    _ y: Double,
    width: Double = 240,
    fontSize: Double = 10
  ) -> LayoutParagraph {
    LayoutParagraph(
      id: id,
      text: text,
      x: x,
      y: y,
      width: width,
      height: fontSize * 1.2,
      fontSize: fontSize,
      bold: false
    )
  }

  private func kept(_ paragraphs: [LayoutParagraph]) -> [Int] {
    ReferencesSection.indicesBeforeReferences(paragraphs).map { paragraphs[$0].id }
  }

  @Test func headingsMatchCommonTitlesNumberingAndSpacing() {
    for text in [
      "References",
      "REFERENCES",
      "R EFERENCES",
      "7. References",
      "VII. Bibliography",
      "A. References:",
      "§ 5 Works Cited",
      "Literaturverzeichnis",
      "Références bibliographiques",
      "Список литературы",
      "参 考 文 献",
      "第五章 参考文献",
      "참고문헌",
      "Tài liệu tham khảo",
    ] {
      #expect(ReferencesSection.isReferencesHeading(text), "\(text)")
    }
    for text: String? in [
      "References 23",
      "References ........ 23",
      "References to earlier work show that the effect persists.",
      "Related work",
      "",
      nil,
    ] {
      #expect(!ReferencesSection.isReferencesHeading(text), "\(String(describing: text))")
    }
  }

  @Test func oneColumnKeepsParagraphsAboveTheHeadingAndTheHeading() {
    let paragraphs = [
      paragraph(0, "Conclusion text.", 50, 100, width: 500),
      paragraph(1, "References", 50, 300, width: 80, fontSize: 12),
      paragraph(2, "[1] A. Author. A paper. 2020.", 50, 330, width: 500),
    ]
    #expect(kept(paragraphs) == [0, 1])
  }

  @Test func centredHeadingDropsFullWidthParagraphsBelowIt() {
    let paragraphs = [
      paragraph(0, "Conclusion text.", 50, 100, width: 500),
      paragraph(1, "REFERENCES", 260, 300, width: 80, fontSize: 12),
      paragraph(2, "[1] A. Author. A paper. 2020.", 50, 330, width: 500),
    ]
    #expect(kept(paragraphs) == [0, 1])
  }

  @Test func headingCentredOverTwoColumnsDropsNarrowFragmentsBelowIt() {
    let paragraphs = [
      paragraph(0, "Left note.", 53, 100, width: 190),
      paragraph(1, "Right note.", 258, 100, width: 190),
      paragraph(2, "REFERENCES", 224, 300, width: 50, fontSize: 7),
      paragraph(3, "Bardhan, P., Alternative approaches.", 53, 320, width: 190),
      paragraph(4, "W., Dividing", 98, 370, width: 43),
      paragraph(5, "(Oxford:", 218, 340, width: 24),
      paragraph(6, "Fafchamps, M., Solidarity networks.", 258, 340, width: 190),
    ]
    #expect(kept(paragraphs) == [0, 1, 2])
  }

  @Test func twoColumnsFollowReadingOrderAroundRightColumnHeading() {
    let paragraphs = [
      paragraph(0, "Left top.", 50, 100),
      paragraph(1, "Left bottom.", 50, 600),
      paragraph(2, "Right top.", 320, 100),
      paragraph(3, "References", 320, 300, width: 80, fontSize: 12),
      paragraph(4, "[1] Entry.", 320, 330),
    ]
    #expect(kept(paragraphs) == [0, 1, 2, 3])
  }

  @Test func twoColumnsDropTheRightColumnAfterLeftColumnHeading() {
    let paragraphs = [
      paragraph(0, "Left top.", 50, 100),
      paragraph(1, "References", 50, 300, width: 80, fontSize: 12),
      paragraph(2, "[1] Entry.", 50, 330),
      paragraph(3, "[2] Entry.", 320, 100),
    ]
    #expect(kept(paragraphs) == [0, 1])
  }

  @Test func pagesWithoutHeadingKeepEveryParagraph() {
    let paragraphs = [paragraph(0, "Body.", 50, 100)]
    #expect(ReferencesSection.headingIndex(in: paragraphs) == nil)
    #expect(kept(paragraphs) == [0])
  }

  @Test func searchStartsInTheSecondHalf() {
    #expect(ReferencesSection.firstSearchedPage(pageCount: 1) == 1)
    #expect(ReferencesSection.firstSearchedPage(pageCount: 4) == 2)
    #expect(ReferencesSection.firstSearchedPage(pageCount: 6) == 3)
    #expect(ReferencesSection.firstSearchedPage(pageCount: 7) == 4)
  }
}
