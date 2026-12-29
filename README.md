<p align="center"><img src="docs/branding/blyp-icon.png" width="128" alt="Biểu tượng Blyp" /></p>
<h1 align="center">Blyp</h1>
<p align="center"><b>Bôi đen. Dịch. Xong.</b><br>App dịch gọn nhẹ cho macOS, dùng ngay trong app bạn đang mở.</p>
<p align="center"><a href="https://github.com/hieuhuynhcao/blyp/releases/latest"><b>Tải bản mới nhất</b></a> · <a href="#cài-đặt">Hướng dẫn cài đặt</a></p>

## Hai phím tắt là đủ

- **⌥D để đọc:** bôi đen chữ, bản dịch hiện ngay bên cạnh.
- **⌥R để viết:** viết bằng tiếng của bạn, Blyp thay bằng bản dịch ngay tại chỗ.

Thích dùng chuột hơn? Bật icon nổi để bấm dịch ngay sau khi bôi đen, và chọn một trong 7 màu cho nút.

## Vì sao chọn Blyp

**Dịch được ngay, không cần tài khoản.** Blyp dùng sẵn Apple Translation, chạy trên máy và miễn phí. macOS chỉ cần tải gói ngôn ngữ một lần.

**Dùng LLM bạn thích.** Thêm Ollama, OpenAI, Gemini, DeepSeek, OpenRouter, Z.ai hoặc API tương thích OpenAI. Lưu nhiều LLM và đổi ngay trong bảng dịch.

**Giữ định dạng.** Đoạn văn, danh sách, tiêu đề, bảng, chữ đậm, chữ nghiêng và link được giữ khi dịch, copy và thay chữ.

**Dịch theo ý bạn.** Tự viết prompt, lưu nhiều mẫu và đổi nhanh khi cần. Có sẵn mẫu *Học tiếng Anh*, kèm danh sách từ đáng học.

**Dịch câu hỏi, không trả lời thay.** Blyp thường nhận ra khi LLM trả lời hoặc bỏ sót nội dung, tự dịch lại và báo cho bạn nếu vẫn chưa ổn.

**Thay chữ an toàn.** Nếu bạn chuyển sang app hoặc ô khác khi đang chờ, Blyp không dán nhầm mà hiện bản dịch trong bảng.

**Đẹp và gọn.** Giao diện Liquid Glass, bảng dịch kéo giãn, chỉnh cỡ chữ được và ở yên trên màn hình cho tới khi bạn đóng. Ghim bảng để mọi lần dịch sau đều hiện ở đúng một vị trí. Viết bằng Swift thuần, không kèm thư viện ngoài.

## Riêng tư

- Dùng Apple Translation hoặc LLM chạy trên máy thì nội dung dịch không rời khỏi máy bạn.
- Bảng dịch luôn ghi rõ **Trên máy** hoặc **Cloud**. Blyp không bao giờ tự chuyển sang cloud.
- API key nằm trong Keychain của macOS.
- Chọn được những app mà Blyp không đọc.

## Và còn nữa

- 11 ngôn ngữ: Việt, Anh, Trung, Hindi, Tây Ban Nha, Pháp, Ả Rập, Bengal, Nga, Bồ Đào Nha, Indonesia. Riêng tiếng Bengal cần dùng LLM.
- Giao diện tiếng Việt và tiếng Anh; sáng, tối hoặc theo hệ thống.
- Theo dõi số token và chi phí ước tính của từng LLM cloud.
- Báo khi có bản mới, tắt được bất cứ lúc nào. Mỗi ngày Blyp chỉ hỏi GitHub số phiên bản mới nhất một lần, không gửi nội dung bạn dịch.

## Cài đặt

Cần **macOS 26** trở lên và máy Mac **Apple Silicon** (M1 trở lên).

### 1. Tải và cài

1. Tải file `.dmg` ở trang [Releases](https://github.com/hieuhuynhcao/blyp/releases/latest).
2. Mở file vừa tải và kéo **Blyp** vào thư mục **Applications**.
3. Mở Blyp từ Applications, đừng mở trực tiếp trong cửa sổ DMG.

### 2. Khi macOS chặn Blyp

Ở lần mở đầu, macOS báo không thể xác minh Blyp vì app chưa đăng ký với Apple. Cách mở:

1. Trong thông báo, bấm **Done** (Xong). **Nút màu xanh Move to Trash sẽ xoá app, đừng bấm nút đó.**
2. Mở menu Apple ở góc trên bên trái → **System Settings** (Cài đặt hệ thống).
3. Chọn **Privacy & Security** (Quyền riêng tư & Bảo mật) ở cột bên trái.
4. Kéo xuống mục **Security** (Bảo mật), tìm dòng nói Blyp đã bị chặn và bấm **Open Anyway** (Vẫn mở).
5. Bấm **Open Anyway** lần nữa, rồi nhập mật khẩu máy hoặc dùng Touch ID.

<p align="center"><img src="docs/images/open-anyway.png" width="640" alt="Bốn bước mở Blyp khi macOS chặn: bấm Done, bấm Open Anyway trong Privacy &amp; Security, bấm Open Anyway lần nữa, nhập mật khẩu máy" /></p>

Không thấy nút **Open Anyway**? Mở lại Blyp để macOS chặn thêm một lần, rồi quay lại mục này ngay.

Chỉ làm bước này với bản tải từ trang Releases của dự án.

### 3. Cấp quyền Accessibility

Blyp cần quyền này để đọc chữ bạn bôi đen và thay chữ trong app khác.

1. Trong hướng dẫn của Blyp, bấm **Cấp quyền**.
2. Trong thông báo của macOS, bấm **Open System Settings** (Mở Cài đặt hệ thống).
3. Bật công tắc cạnh **Blyp**.

Bạn cũng có thể tự vào **System Settings → Privacy & Security → Accessibility** (Trợ năng). Nếu chưa có Blyp trong danh sách, bấm **+** và chọn Blyp trong Applications.

### 4. Dịch thử

Mở Notes, gõ một câu tiếng Anh, bôi đen rồi nhấn **⌥D** (Option + D). Nếu Blyp báo thiếu gói ngôn ngữ, vào **Cài đặt → LLM** để tải.

### Cập nhật

Khi Blyp báo có bản mới, bấm **Cập nhật**. Blyp tải bản mới từ GitHub, kiểm tra chữ ký, thay bản cũ rồi tự mở lại. Blyp không bao giờ tự cài khi bạn chưa bấm.

Từ bản 1.0.2 trở về trước, hoặc khi Blyp không tự cập nhật được: thoát Blyp, kéo bản mới vào Applications và chọn **Replace** (Thay thế). Cài đặt của bạn vẫn được giữ.

- macOS có thể chặn lại: làm như mục 2.
- macOS hỏi quyền đọc API key đã lưu: nhập mật khẩu máy và bấm **Always Allow** (Luôn cho phép).

### Phím tắt không chạy?

Thường là do thiếu quyền Accessibility. Blyp sẽ tự mở màn hình hướng dẫn, hoặc bạn làm như sau:

1. Vào **System Settings → Privacy & Security → Accessibility**.
2. Chọn Blyp, bấm **−** để xoá, rồi thêm lại và bật lên.
3. Thoát hẳn Blyp và mở lại.

Nếu bạn cập nhật từ bản 1.0.0, cần làm việc này một lần.

---

Mã nguồn mở theo giấy phép [MIT](LICENSE). Blyp được phát triển từ [TypeTide](https://github.com/everettjf/typetide), © 2026 AtomSprout.
