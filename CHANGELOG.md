# Thay đổi

## 1.1.0-beta.1

**Bản thử cho macOS 15.** Bản này chưa được thử đầy đủ trên máy macOS 15 thật, nên có thể còn lỗi. Nếu máy bạn chạy macOS 26 trở lên, hãy dùng [bản chính thức](https://github.com/hieuhuynhcao/blyp/releases/latest).

- Chạy được từ macOS 15.
- Trên macOS 15, bảng dịch dùng nền mờ. Liquid Glass chỉ có từ macOS 26.
- Lần đầu dùng Apple Translation, vào **Cài đặt → LLM** và bấm **Tải ngôn ngữ…**.
- Khi có bản 1.1.0 chính thức, Blyp sẽ báo cho bạn.

### Muốn tiện hơn? Dùng LLM qua API key

Nếu bạn đã có API key của Gemini, OpenAI, DeepSeek, OpenRouter hoặc Z.ai, bạn có thể dùng ngay mà không cần tải gói ngôn ngữ của Apple. Cách này cũng dịch được tiếng Bengal và dùng được prompt riêng.

**Thêm API key:**

1. Tạo key ở trang của nhà cung cấp: [Gemini](https://aistudio.google.com/apikey) · [OpenAI](https://platform.openai.com/api-keys) · [DeepSeek](https://platform.deepseek.com/api_keys) · [OpenRouter](https://openrouter.ai/settings/keys) · [Z.ai](https://z.ai/manage-apikey/apikey-list).
2. Trong Blyp, vào **Cài đặt → LLM**, bấm **Thêm LLM** và chọn nhà cung cấp. Base URL được điền sẵn.
3. Dán key vào ô **API key**, rồi nhập tên **Model** đúng như nhà cung cấp ghi. Xem tên model: [Gemini](https://ai.google.dev/gemini-api/docs/models) · [OpenAI](https://platform.openai.com/docs/models) · [DeepSeek](https://api-docs.deepseek.com/quick_start/pricing) · [OpenRouter](https://openrouter.ai/models) · [Z.ai](https://docs.z.ai/guides/overview/pricing).
4. Bấm **Kiểm tra kết nối**. Khi hiện **Sẵn sàng**, bấm **Lưu**.
5. Ở mục **LLM mặc định**, chọn LLM vừa thêm.

**Key của bạn được giữ thế nào:**

- Key nằm trong Keychain của macOS, trên máy bạn.
- Blyp không có server riêng. Key chỉ được gửi thẳng tới nhà cung cấp bạn chọn, qua HTTPS, để xác thực.
- Key không được ghi vào nhật ký hay báo cáo chẩn đoán. Mã nguồn công khai để bạn tự kiểm tra.

**Cần biết:** khi dùng cách này, chữ bạn dịch được gửi tới nhà cung cấp đó và có thể tính phí. Với nội dung riêng tư, hãy chọn **Apple** hoặc LLM chạy trên máy.

Gặp lỗi? [Báo tại đây](https://github.com/hieuhuynhcao/blyp/issues), kèm phiên bản macOS và app bạn đang dịch.

## 1.0.1

- ⌥R không còn dán nhầm chỗ: nếu bạn đổi sang app hoặc ô nhập khác trong lúc chờ dịch, Blyp hiện bản dịch trong bảng để bạn tự Thay chữ hoặc Sao chép.
- Khi thiếu quyền Accessibility, Blyp tự mở màn hình hướng dẫn cấp lại quyền, cả khi mở app lẫn khi nhấn ⌥D hoặc ⌥R.
- Nhận đúng ngôn ngữ của nhiều câu ngắn trước đây bị báo "Không nhận ra ngôn ngữ", như "hi my name is Hieu" hay "toi dang hoc".
- Xem giấy phép ngay trong mục Giới thiệu.
- App được ký bằng một chứng chỉ cố định và bật Hardened Runtime. Vì chữ ký khác bản 1.0.0, lần cập nhật này cần cấp lại quyền Accessibility.

## 1.0.0

Bản phát hành đầu tiên.

- Bôi đen chữ ở app bất kỳ rồi nhấn ⌥D để dịch, hoặc ⌥R để thay chữ đang viết bằng bản dịch.
- Dịch bằng Apple Translation ngay trên máy, Ollama, hoặc API tương thích OpenAI (Gemini, OpenAI, DeepSeek, OpenRouter, Z.ai).
- Giữ đoạn, danh sách, bảng, chữ đậm/nghiêng và link.
- Prompt tự chỉnh, theo dõi token và chi phí ước tính.
- Giao diện tiếng Việt và tiếng Anh.
