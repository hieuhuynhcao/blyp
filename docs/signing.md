# Ký và phát hành

Bản phát hành được ký bằng chứng chỉ tự ký **Blyp Release**. Chứng chỉ này không thay thế Apple Developer: macOS vẫn chặn ở lần mở đầu. Nó giữ cho danh tính của app không đổi giữa các bản, để macOS có thể nhận ra bản cập nhật.

Từ 1.0.3, Blyp tự cập nhật khi người dùng bấm **Cập nhật**. App chỉ nhận bản có chữ ký hợp lệ, đúng `com.hansel.blyp` và đúng chứng chỉ này. Dấu vân tay nằm trong `UpdatePackage.swift`, và test so nó với `scripts/release-certificate.sha1`. Đổi chứng chỉ thì các bản đã cài sẽ từ chối bản mới, và người dùng phải tải bằng tay.

Mất khoá riêng thì không tạo lại được đúng chứng chỉ này. Khi đó phải dùng chứng chỉ mới, mọi người dùng phải tự tải bản mới và cấp lại quyền.

## Tạo chứng chỉ (một lần)

```bash
mkdir -m 700 ~/Blyp-Signing && cd ~/Blyp-Signing
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
  -keyout key.pem -out cert.pem -subj "/CN=Blyp Release" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning"
/usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -name "Blyp Release" -out BlypRelease.p12
security import BlypRelease.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
rm key.pem
```

Lưu `BlypRelease.p12` ở hai nơi ngoài máy này, và lưu mật khẩu của nó trong trình quản lý mật khẩu. Không đưa file vào repo.

Ghi dấu vân tay SHA-1 (thông tin công khai) vào `scripts/release-certificate.sha1`:

```bash
/usr/bin/openssl x509 -in ~/Blyp-Signing/cert.pem -noout -fingerprint -sha1 | sed 's/.*=//; s/://g'
```

## Chuyển sang máy khác

Chép `BlypRelease.p12` sang máy mới rồi chạy lại lệnh `security import` ở trên.

## Ra bản mới

1. Ghi thay đổi dưới `## X.Y.Z` trong `CHANGELOG.md` và commit.
2. `scripts/release.sh X.Y.Z`: test, build, ký, tạo DMG. Script dừng nếu chữ ký không phải của chứng chỉ trên.
3. Thử file DMG.
4. `scripts/release.sh publish`.

File trên trang Release phải tên `Blyp-X.Y.Z.dmg` với tag `vX.Y.Z`, vì app tự ghép địa chỉ tải từ số phiên bản.

## Thử cập nhật trên máy

Build bản cũ với `SWIFT_ACTIVE_COMPILATION_CONDITIONS=UPDATE_TEST` và ký như bản phát hành: bản này hỏi `http://127.0.0.1:8931` thay cho GitHub, 5 giây sau khi mở. Server cục bộ cần có `/latest` (`{"tag_name":"vX.Y.Z"}`) và `/releases/download/vX.Y.Z/Blyp-X.Y.Z.dmg`. `release.sh` dừng nếu địa chỉ thử lọt vào bản phát hành.
