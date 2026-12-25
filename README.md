<p align="center"><img src="docs/branding/blyp-icon.png" width="128" alt="Blyp icon" /></p>
<h1 align="center">Blyp</h1>

App dịch cá nhân trên thanh menu macOS: bôi đen chữ ở app bất kỳ để xem bản dịch, hoặc viết bằng tiếng của bạn rồi đổi thành bản dịch ngay tại chỗ.

- macOS 26+, Apple Silicon. Swift, SwiftUI và AppKit, không dùng gói ngoài.
- Ngôn ngữ mặc định: Anh ↔ Việt.
- Dịch bằng Apple Translation (mặc định, chạy trên máy), Ollama, hoặc API tương thích OpenAI.
- Prompt tự chỉnh cho Ollama và API (Settings → Prompts), đổi nhanh ngay trong bảng dịch.
- Phím tắt mặc định: ⌥D để dịch, ⌥R để viết lại tại chỗ.

## Build và test

```bash
xcodebuild -project macos/TypeTide.xcodeproj -scheme TypeTide \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= test
```

## Nguồn gốc

Blyp được fork từ [TypeTide](https://github.com/everettjf/typetide), © 2026 AtomSprout, giấy phép MIT (xem [LICENSE](LICENSE)). Thư mục `windows/` và phần lớn `docs/` là của bản gốc, Blyp không sửa.
