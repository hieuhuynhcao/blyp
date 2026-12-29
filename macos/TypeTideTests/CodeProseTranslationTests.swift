import XCTest
@testable import TypeTide

/// Answers like a model: every letter in capitals, codes and layout untouched.
private struct CapitalsProvider: TranslationProvider {
    let id = "capitals"
    var usesPrompt = true
    /// Models often leave out the backslashes that make "*" a plain character.
    var dropsBackslashes = false
    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        var text = request.text.uppercased()
        if dropsBackslashes { text = text.replacingOccurrences(of: "\\", with: "") }
        return AsyncThrowingStream { $0.yield(text); $0.finish() }
    }
}

@MainActor
final class CodeProseTranslationTests: XCTestCase {
    private func translate(_ text: String, _ document: RichDocument? = nil, joinsLines: Bool = true, useCache: Bool = false,
                           using provider: CapitalsProvider = CapitalsProvider()) async throws -> String {
        var full = ""
        for try await event in TranslationService.shared.stream(text: text, document: document, from: .vietnamese, to: .english,
                                                                joinsLines: joinsLines, useCache: useCache, using: provider) {
            switch event {
            case .delta(let text): full += text
            case .replace(let text): full = text
            case .reset: full = ""
            case .warning: XCTFail("warning")
            }
        }
        return full
    }

    private func chat() throws -> RichDocument {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/ai-chat.html")
        return try XCTUnwrap(HTMLReader.document(String(contentsOf: file, encoding: .utf8)))
    }

    private let code = "# Đọc bảng doanh thu của tháng này\nimport pandas as pd\ndf = pd.read_csv(\"doanh_thu.csv\")"

    private func plain(_ blocks: [RichDocument.Block]) -> [String] { blocks.map { $0.spans.map(\.text).joined() } }

    func testAPromptInAChatIsTranslated() async throws {
        let source = try chat()
        for provider in [CapitalsProvider(), .init(dropsBackslashes: true), .init(usesPrompt: false)] {
            let result = Markdown.document(try await translate(source.plainText, source, using: provider)).blocks
            XCTAssertEqual(plain(result), [
                "PROMPT VIẾT BÁO CÁO THÁNG",
                "BẠN CÓ THỂ DÁN ĐOẠN SAU VÀO CUỘC TRÒ CHUYỆN MỚI:",
                "BẠN LÀ TRỢ LÝ PHÂN TÍCH SỐ LIỆU CHO MỘT CHUỖI CỬA HÀNG SÁCH.",
                "HÃY ĐỌC BẢNG DOANH THU TÔI GỬI VÀ VIẾT **BÁO CÁO** NGẮN CHO TRƯỞNG PHÒNG.",
                "YÊU CẦU:",
                "NÊU BA CỬA HÀNG CÓ DOANH THU CAO NHẤT.",
                "GIẢI THÍCH VÌ SAO THÁNG NÀY GIẢM SO VỚI THÁNG TRƯỚC.",
                "CHỈ DÙNG SỐ LIỆU CÓ TRONG BẢNG DOANH_THU.",
                "GHI RÕ NGUỒN, VÍ DỤ https://example.com/bao_cao*thang.html.",
                "ĐỀ XUẤT HAI VIỆC NÊN LÀM TRONG THÁNG TỚI.",
                "KHÔNG THÊM LỜI CHÀO Ở ĐẦU BÁO CÁO.",
                "SAU ĐÓ CHẠY LỆNH NÀY:",
                ""
            ])
            XCTAssertEqual(result.map(\.kind).filter { if case .item = $0 { true } else { false } }, [
                .item(level: 0, number: 1), .item(level: 0, number: 2), .item(level: 1, number: nil), .item(level: 1, number: nil), .item(level: 0, number: 3)
            ])
            XCTAssertEqual(result.last?.kind, .code(code))
            // Nothing in the box became formatting.
            XCTAssertFalse(result.contains { $0.spans.contains { $0.bold || $0.italic || $0.code } })
        }
    }

    func testTextThatMayBeReplacedKeepsItsBox() async throws {
        let source = try chat()
        let result = Markdown.document(try await translate(source.plainText, source, joinsLines: false)).blocks
        XCTAssertEqual(result.count, 5)
        XCTAssertEqual(result[2].kind, source.blocks[2].kind)
        let fenced = "Ghi chú:\n```\nHãy viết câu trả lời ngắn gọn và dễ hiểu.\n```"
        let replaced = try await translate(fenced, joinsLines: false)
        XCTAssertEqual(replaced, "GHI CHÚ:\n```\nHãy viết câu trả lời ngắn gọn và dễ hiểu.\n```")
    }

    func testAnOldTranslationIsNotShownAgain() async throws {
        let source = try chat()
        // What an earlier request, or one that keeps the box, leaves in the cache.
        let old = try await translate(source.plainText, source, joinsLines: false, useCache: true)
        XCTAssertTrue(old.contains("Bạn là trợ lý"))
        let new = try await translate(source.plainText, source, useCache: true)
        XCTAssertTrue(new.contains("BẠN LÀ TRỢ LÝ"))
        let again = try await translate(source.plainText, source, useCache: true)
        XCTAssertEqual(again, new)

        let fenced = "Ghi chú số \(UUID().uuidString.count):\n```\nHãy viết câu trả lời ngắn gọn và dễ hiểu.\n```"
        _ = try await translate(fenced, joinsLines: false, useCache: true)
        let read = try await translate(fenced, useCache: true)
        XCTAssertTrue(read.contains("HÃY VIẾT"))
    }

    func testLayoutOfABoxIsKept() async throws {
        let box = """
        # Vai trò
        Bạn là *biên tập viên* của tạp chí, luôn chạy `git status` trước khi làm.
        Dòng này đứng ngay dưới dòng trên và phải ở một dòng riêng.

        > Khách hàng nói rằng hàng tới chậm ba ngày.
        > Họ vẫn muốn mua thêm vào tháng sau.

        1. Việc đầu tiên cần làm trong tuần này
           giải thích thêm cho việc đầu tiên
        2. Việc thứ hai cần làm trong tuần này
           + Phần nhỏ của việc thứ hai
        a) Lựa chọn thứ nhất cho cả nhóm
        """
        let source = RichDocument(blocks: [.init(kind: .paragraph, spans: [.init(text: "Mẫu")]), .init(kind: .code(box))])
        for provider in [CapitalsProvider(), .init(dropsBackslashes: true), .init(usesPrompt: false)] {
            let result = Markdown.document(try await translate("x", source, using: provider)).blocks
            XCTAssertEqual(plain(result), [
                "MẪU",
                "# VAI TRÒ\nBẠN LÀ *BIÊN TẬP VIÊN* CỦA TẠP CHÍ, LUÔN CHẠY `git status` TRƯỚC KHI LÀM.\nDÒNG NÀY ĐỨNG NGAY DƯỚI DÒNG TRÊN VÀ PHẢI Ở MỘT DÒNG RIÊNG.",
                "KHÁCH HÀNG NÓI RẰNG HÀNG TỚI CHẬM BA NGÀY.\nHỌ VẪN MUỐN MUA THÊM VÀO THÁNG SAU.",
                "VIỆC ĐẦU TIÊN CẦN LÀM TRONG TUẦN NÀY\nGIẢI THÍCH THÊM CHO VIỆC ĐẦU TIÊN",
                "VIỆC THỨ HAI CẦN LÀM TRONG TUẦN NÀY",
                "PHẦN NHỎ CỦA VIỆC THỨ HAI",
                "A) LỰA CHỌN THỨ NHẤT CHO CẢ NHÓM"
            ])
            XCTAssertEqual(result.map(\.quote), [0, 0, 1, 0, 0, 0, 0])
            XCTAssertEqual(result[5].kind, .item(level: 1, number: nil))
            XCTAssertFalse(result.contains { $0.spans.contains { $0.bold || $0.italic || $0.code } })
        }
    }

    func testBoxesInPlainText() async throws {
        let prose = "Dán đoạn này:\n\n```text\nBạn là **trợ lý** viết báo cáo cho phòng kinh doanh của chúng tôi\nhãy trả lời bằng tiếng Việt, xem https://example.com/a_b.\n\n1. Dùng câu ngắn.\n2. Chạy `npm test` khi xong.\n```\n\nCảm ơn bạn."
        for provider in [CapitalsProvider(), .init(usesPrompt: false)] {
            let result = try await translate(prose, using: provider)
            XCTAssertEqual(result, "DÁN ĐOẠN NÀY:\n\nBẠN LÀ **TRỢ LÝ** VIẾT BÁO CÁO CHO PHÒNG KINH DOANH CỦA CHÚNG TÔI\nHÃY TRẢ LỜI BẰNG TIẾNG VIỆT, XEM https://example.com/a_b.\n\n1. DÙNG CÂU NGẮN.\n2. CHẠY `npm test` KHI XONG.\n\nCẢM ƠN BẠN.")
        }
        let code = "Chạy lệnh:\n```sh\nnpm install\n```\nvà `npm test`."
        let kept = try await translate(code)
        XCTAssertEqual(kept, "CHẠY LỆNH:\n```sh\nnpm install\n```\nVÀ `npm test`.")
    }

    func testCodeInTheSameSelectionIsUntouched() async throws {
        for sample in try codeProseSamples("code-blocks") {
            let source = RichDocument(blocks: [.init(kind: .paragraph, spans: [.init(text: "Xem đoạn sau")]), .init(kind: .code(sample.text))])
            let result = Markdown.document(try await translate("x", source)).blocks
            XCTAssertEqual(result.last?.kind, .code(sample.text), sample.name)
        }
    }

    func testASelectionThatIsAllCodeStaysPlainText() throws {
        let document = try XCTUnwrap(HTMLReader.document("<pre>Hãy viết câu trả lời ngắn gọn và dễ hiểu.</pre>"))
        XCTAssertFalse(document.hasTextOutsideCode)
    }
}
