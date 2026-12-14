import ReaderCore
import XCTest

final class AnnotationExportTests: XCTestCase {
  private var annotations: [ReaderAnnotation] {
    [
      annotation("c", page: 5, y: 20, text: "Methods\nsentence", comment: "check this"),
      annotation("a", page: 1, y: 50, text: "Preface remark"),
      annotation("b", page: 3, y: 10, text: "Background claim"),
      annotation("d", page: 5, y: 10, comment: "standalone note"),
    ]
  }

  func testFlatMarkdownUsesReadingOrderAndNestedComments() {
    XCTAssertEqual(
      ReaderAnnotationExport.format(annotations, as: .markdown, title: " Paper.pdf "),
      "# Paper.pdf\n\n- Preface remark (p. 1)\n- Background claim (p. 3)\n"
        + "- standalone note (p. 5)\n- Methods sentence (p. 5)\n  - check this\n"
    )
  }

  func testOutlineMarkdownKeepsAncestorsAndUsesLaterEntryForPageTies() {
    let outline: [ReaderAnnotationExportOutlineEntry] = [
      .init(title: " Introduction\n ", page: 2, depth: 0),
      .init(title: "Background", page: 3, depth: 1),
      .init(title: "Unused", page: 4, depth: 1),
      .init(title: "Methods", page: 5, depth: 0),
      .init(title: "\u{00A0}", page: 5, depth: 1),
      .init(title: "Empty", page: 9, depth: 1),
    ]
    XCTAssertEqual(
      ReaderAnnotationExport.format(annotations, as: .markdownOutline, outline: outline),
      "- Preface remark (p. 1)\n- **Introduction**\n  - **Background**\n"
        + "    - Background claim (p. 3)\n- **Methods**\n  - **Untitled**\n"
        + "    - standalone note (p. 5)\n    - Methods sentence (p. 5)\n      - check this\n"
    )
  }

  func testPlainTextSeparatesItemsAndUsesCommentAsExcerpt() {
    XCTAssertEqual(
      ReaderAnnotationExport.format([annotations[0], annotations[3]], as: .text, title: "Paper"),
      "Paper\n\np. 5\nstandalone note\n\np. 5\nMethods sentence\nComment: check this\n"
    )
  }

  func testBothContextFormatsUseOptionalProvider() {
    let items = Array(annotations.prefix(2))
    let provide: (ReaderAnnotation) -> String? = { annotation in
      annotation.id == "c" ? "Before.\nMethods sentence.  After." : nil
    }
    XCTAssertEqual(
      ReaderAnnotationExport.format(items, as: .markdownContext, context: provide),
      "- Preface remark (p. 1)\n- Methods sentence (p. 5)\n"
        + "  - check this\n  - Context: Before. Methods sentence. After.\n"
    )
    XCTAssertEqual(
      ReaderAnnotationExport.format(items, as: .textContext, context: provide),
      "p. 1\nPreface remark\n\np. 5\nMethods sentence\n"
        + "Comment: check this\nContext: Before. Methods sentence. After.\n"
    )
    XCTAssertEqual(
      ReaderAnnotationExport.format(items, as: .textContext),
      ReaderAnnotationExport.format(items, as: .text)
    )
    XCTAssertEqual(
      ReaderAnnotationExport.format([annotation("empty", page: 2)], as: .markdownContext) { _ in "Context only" },
      "- (p. 2)\n  - Context: Context only\n"
    )
    _ = ReaderAnnotationExport.format(items, as: .markdown) { _ in
      XCTFail("A context-free format must never call the provider")
      return nil
    }
  }

  func testSortsByFirstRectangleAndTimestampAndPreservesInputOrderForTies() {
    let items = [
      annotation("later", page: 1, x: 5, y: 1, text: "Later", createdAt: "2026-10-02"),
      annotation("right", page: 1, x: 6, y: 1, text: "Right"),
      annotation("first-tie", page: 1, x: 5, y: 1, text: "First tied annotation"),
      annotation("second-tie", page: 1, x: 5, y: 1, text: "Second tied annotation"),
      annotation("below", page: 1, x: 0, y: 2, text: "Below"),
      annotation("no-rect", page: 1, text: "No rectangle"),
    ]
    XCTAssertEqual(
      ReaderAnnotationExport.format(items, as: .markdown),
      "- No rectangle (p. 1)\n- First tied annotation (p. 1)\n- Second tied annotation (p. 1)\n"
        + "- Later (p. 1)\n- Right (p. 1)\n- Below (p. 1)\n"
    )
  }

  func testEmptyInputAndWhitespaceMatchDesktopLineEndings() {
    for format in ReaderAnnotationExportFormat.allCases {
      XCTAssertEqual(ReaderAnnotationExport.format([], as: format), "\n")
    }
    let blank = annotation("blank", page: 1, text: "\u{FEFF}\t\u{2029}")
    XCTAssertEqual(ReaderAnnotationExport.format([blank], as: .markdown, title: "Paper"), "# Paper\n\n")
    XCTAssertEqual(ReaderAnnotationExport.format([blank], as: .text, title: "Paper"), "Paper\n")
  }

  func testFileNamesDropDocumentExtensionAndSanitizeTitle() {
    XCTAssertEqual(ReaderAnnotationExport.fileName(title: "A/B.PDF", format: .text), "A-B annotations.txt")
    XCTAssertEqual(ReaderAnnotationExport.fileName(title: "", format: .markdown), "Document annotations.md")
    XCTAssertEqual(
      ReaderAnnotationExport.fileName(title: "Paper.epub", format: .textContext),
      "Paper annotations with context.txt"
    )
    XCTAssertEqual(
      ReaderAnnotationExport.fileName(title: "Paper.pdf", format: .markdownContext),
      "Paper annotations with context.md"
    )
  }

  func testContextSnippetReusesDesktopBoundsAndEllipsis() {
    XCTAssertEqual(
      ReaderAnnotationExport.contextSnippet(in: " Before.\nQuoted text. After. ", around: "Quoted text"),
      "Before. Quoted text. After."
    )
    XCTAssertNil(ReaderAnnotationExport.contextSnippet(in: "all text", around: "all text"))
    XCTAssertNil(ReaderAnnotationExport.contextSnippet(in: "all text", around: "missing"))
    let prefix = String(repeating: "a", count: 125)
    let suffix = String(repeating: "b", count: 125)
    let quote = String(repeating: "q", count: 161)
    XCTAssertEqual(
      ReaderAnnotationExport.contextSnippet(in: prefix + quote + suffix, around: quote),
      "…" + prefix.suffix(120) + "…" + suffix.prefix(120) + "…"
    )
    XCTAssertEqual(
      ReaderAnnotationExport.contextSnippet(forNoteIn: prefix),
      prefix.prefix(120) + "…"
    )
  }

  private func annotation(
    _ id: String,
    page: Int,
    x: Double = 10,
    y: Double? = nil,
    text: String = "",
    comment: String = "",
    createdAt: String = "2026-10-01"
  ) -> ReaderAnnotation {
    ReaderAnnotation(
      id: id, page: page, kind: comment.isEmpty ? .highlight : .comment,
      text: text, comment: comment, color: "#fff36a",
      rects: y.map { [.init(x: x, y: $0, width: 5, height: 5)] } ?? [],
      createdAt: createdAt
    )
  }
}
