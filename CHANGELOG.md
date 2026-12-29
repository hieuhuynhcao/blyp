# Thay đổi

## 1.0.5

- **Ghim bảng dịch:** bấm nút ghim ở đầu bảng để cố định vị trí và cỡ. Mọi lần dịch sau đều hiện đúng chỗ đó, kể cả sau khi đóng bảng hoặc mở lại Blyp. Kéo hoặc đổi cỡ bảng thì chỗ ghim đổi theo. Bấm lần nữa để bảng lại hiện gần chỗ bôi đen. Nút này khác nút Ghim đã bỏ ở 1.0.3, vốn chỉ giữ cho bảng không tự đóng.
- Khi đang ghim, dịch đoạn mới sẽ thay nội dung ngay trong bảng, không nháy. Bảng giữ nguyên cỡ, chữ dài thì cuộn.
- Có nhiều màn hình, Blyp nhớ chỗ ghim theo màn hình. Rút màn hình đó ra thì bảng tạm sang màn hình còn lại, cắm lại thì về chỗ cũ.
- **Nút B nổi bật hơn:** nền màu đặc và viền trắng, dễ thấy trên mọi nền. Nút không tự ẩn khi bạn đang rê chuột trên nó.
- **Chọn màu nút B:** 7 kiểu trong Cài đặt → Giao diện: Tím Blyp (mặc định), San hô, Cực tím, Hoàng hôn, Vịnh xanh, Bạc hà, Chanh vàng. Chỉ nút B đổi màu, phần còn lại của app vẫn dùng màu tím.
- **Sáng, Tối hoặc Theo hệ thống:** chọn ở đầu trang Giao diện, áp dụng cho bảng dịch, Cài đặt và menu của Blyp. Đổi lúc bảng đang mở thì chỉ màu thay đổi, Blyp không dịch lại. Biểu tượng trên thanh menu vẫn theo màu thanh menu của macOS.
- **Số chú thích trong PDF:** "technique⁹" copy ra thành "technique9" nay hiện số nhỏ ở trên và không còn làm câu bị ngắt đôi. Có tác dụng với Apple Translation, Ollama và LLM trên cloud, khi đọc chữ không sửa được. Chỗ nào không chắc là chú thích thì Blyp giữ nguyên như bản gốc.
- Văn xuôi nằm trong khung code, như prompt trong chat AI, nay được dịch. Code thật vẫn giữ nguyên.
- Sửa lỗi dòng đầu của bản dịch đôi khi nằm sát mép trên khi bảng vừa mở.

## 1.0.4

- Ký hiệu toán đơn giản hiện đúng dạng: "QN" copy từ PDF hiện thành Q với chữ N nhỏ ở dưới, còn "x1, x2" thành x với số nhỏ ở dưới. Số mũ chỉ hiện khi văn bản cho thấy rõ là bình phương hoặc luỹ thừa. Chỉ áp dụng khi dịch bằng LLM trên cloud và đọc chữ không sửa được. LLM đoán chỗ nào bị mất chỉ số nên đôi khi bỏ sót hoặc đoán nhầm. Hiển thị được chỉ số trên, chỉ số dưới, chữ Hy Lạp và các dấu như ≤, ×, →.
- Sao chép vào Word hay Google Docs giữ chỉ số. Dán vào chỗ chỉ nhận chữ thuần thì dùng đúng dạng trong bản gốc ("QN"), hoặc "Q_N" nếu bản gốc không có.
- **Thay chữ**, ⌥R và Services không còn dán kèm dấu `$` do LLM tự thêm quanh các ký hiệu này.
- Với ⌥R, Services, ô đang soạn và LLM chạy trên máy, Blyp dặn LLM giữ nguyên ký hiệu và tên biến như bản gốc.
- Công thức phức tạp như phân số, và bản gốc vốn viết bằng LaTeX, vẫn giữ nguyên. Giá tiền, `$PATH`, code và địa chỉ web không bị đụng tới.

## 1.0.3

- Đọc chữ copy từ PDF tốt hơn: câu bị ngắt dòng được nối lại cả khi dòng sau bắt đầu bằng chữ hoa, số, dấu ngoặc hoặc địa chỉ web, và mục danh sách dài không còn bị tách đôi.
- Paper hai cột copy từ trình duyệt không còn bị vỡ câu, kể cả trích dẫn nhiều tác giả.
- PDF mở bằng Preview: câu cũng được nối lại. Đổi lại, bảng dịch không giữ chữ in đậm của PDF.
- Từ bị gạch nối ở cuối dòng được ghép lại ("coun-" và "tries" thành "countries"). Từ có gạch nối thật như "well-known" giữ nguyên.
- ⌥R, Services và ô đang soạn luôn giữ nguyên từng dòng bạn viết.
- Bảng dịch ở yên khi bạn bấm ra ngoài hoặc đổi app. Đóng bằng nút X, hoặc bấm vào bảng rồi nhấn Esc. Nút Ghim đã bỏ vì không còn cần.
- **Thay chữ** kiểm tra lại đúng app, đúng ô và đoạn gốc còn được chọn trước khi dán. Nếu không khớp, Blyp giữ bảng mở và nói rõ, không dán bừa. Nút này dùng được cả khi bạn đã chuyển sang app khác: Blyp tự quay lại đúng cửa sổ rồi mới dán.
- Sau khi dán, Blyp kiểm tra chữ đã đổi chưa. Nếu app chưa nhận lệnh dán, bảng hiện lại để bạn bấm lần nữa hoặc sao chép. App nhận lệnh dán chậm không còn bị dán nhầm nội dung cũ trong clipboard.
- **Tự cập nhật:** bấm **Cập nhật** khi có bản mới, Blyp tải từ GitHub, kiểm tra chữ ký, thay bản cũ rồi mở lại. Blyp không bao giờ tự cài khi bạn chưa bấm. Lần này vẫn cần cài bằng tay, từ bản sau mới dùng được.
- Có bản mới, Blyp hiện một thông báo nhỏ đúng một lần cho mỗi phiên bản. Mục **Cập nhật** trong Cài đặt cho biết phiên bản đang dùng.
- Khi macOS hỏi mật khẩu để đọc API key, bảng dịch không còn bị đóng: nhập xong, Blyp dịch tiếp ngay trong bảng đó. Mỗi key chỉ được đọc một lần cho mỗi lần mở app, nên macOS ít hỏi lại hơn.
- Bảng dịch không còn sót nửa dòng chữ gốc bên dưới bản dịch.

## 1.0.2

- Khi macOS hỏi mật khẩu để đọc API key, bảng dịch không còn bị đóng: nhập xong, Blyp dịch tiếp ngay trong bảng đó.
- Blyp chỉ đọc mỗi API key một lần cho mỗi lần mở app, nên macOS ít hỏi lại hơn.
- Nếu bạn từ chối hộp thoại đó, Blyp nói rõ lý do và cho thử lại.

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
