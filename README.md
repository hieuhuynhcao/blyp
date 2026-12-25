<p align="center"><img src="docs/branding/blyp-icon.png" width="128" alt="Blyp icon" /></p>
<h1 align="center">Blyp</h1>

App dịch cho macOS: bôi đen chữ ở app bất kỳ để xem bản dịch, hoặc viết bằng tiếng của bạn rồi đổi thành bản dịch ngay tại chỗ.

- macOS 26+, Apple Silicon. Swift, SwiftUI và AppKit, không dùng gói ngoài.
- Ngôn ngữ mặc định: Anh ↔ Việt.
- Dịch bằng Apple Translation (mặc định, chạy trên máy), Ollama, hoặc API tương thích OpenAI.
- Lưu nhiều LLM (Settings → LLMs), đổi ngay trong bảng dịch. Bảng luôn ghi "Trên máy" hoặc "Cloud"; khi lỗi, Blyp không tự chuyển sang LLM khác. API key nằm trong Keychain.
- Settings → Mức sử dụng: số token và chi phí ước tính theo tháng của từng LLM cloud. Giá do bạn nhập.
- Giao diện tiếng Việt (mặc định) hoặc tiếng Anh, đổi trong mục Chung. Có thể ẩn app khỏi Dock.
- Prompt tự chỉnh cho Ollama và API (Settings → Prompts), đổi nhanh ngay trong bảng dịch.
- Giữ đoạn, danh sách, tiêu đề, bảng, đậm/nghiêng và link khi dịch, copy và thay chữ. Tắt được trong Settings → Behavior → Keep formatting.
- Phím tắt mặc định: ⌥D để dịch, ⌥R để viết lại tại chỗ. Nếu bạn đổi sang app hoặc ô nhập khác trong lúc chờ, Blyp không dán mà hiện bản dịch trong bảng.

## Cài đặt

Tải bản mới nhất ở trang [Releases](https://github.com/hieuhuynhcao/blyp/releases/latest), rồi làm theo [hướng dẫn cài đặt](docs/install.md). Cần macOS 26 trở lên và máy Apple Silicon. App chưa được Apple xác nhận nên macOS sẽ chặn ở lần mở đầu.

Mỗi ngày một lần, Blyp hỏi GitHub xem có bản mới không và chỉ hiện thông báo. Tắt được trong mục Chung.

## Tương thích định dạng

| App | Đọc | Thay chữ (Replace) |
|---|---|---|
| Notes | chưa thử | chưa thử |
| Word | chưa thử | chưa thử |
| Brave | chưa thử | chưa thử |
| Google Docs | chưa thử | chưa thử |
| Claude | chưa thử | chưa thử |
| VS Code | chưa thử (thiết kế: chữ thuần) | chưa thử |

## Build và test

```bash
xcodebuild -project macos/TypeTide.xcodeproj -scheme TypeTide \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= test
```

Cần Xcode 27. GitHub Actions chạy cùng bộ test này cho nhánh `blyp` và mỗi pull request. Cách ký và phát hành: [docs/signing.md](docs/signing.md).

## Nguồn gốc

Blyp được fork từ [TypeTide](https://github.com/everettjf/typetide), © 2026 AtomSprout, giấy phép MIT (xem [LICENSE](LICENSE), cũng có trong app và file DMG). Thư mục `windows/`, `README.zh-CN.md` và phần lớn `docs/` là của bản gốc, Blyp không sửa.
