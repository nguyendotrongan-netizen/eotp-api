# eOTP API

[English](README.md) · Tiếng Việt

eOTP là một API gửi mã OTP qua SMS, Voice và Zalo, không cần đăng ký brandname.

Kho này có mọi thứ bạn cần để gọi API eOTP từ mã của mình:

- [`openapi.yaml`](openapi.yaml): mô tả OpenAPI 3.1 của mọi endpoint công khai
- [`examples/quickstart.sh`](examples/quickstart.sh): trọn luồng bằng `curl` + `jq`
- [`examples/node/quickstart.mjs`](examples/node/quickstart.mjs): Node.js 18 trở lên, không cần gói ngoài
- [`examples/python/quickstart.py`](examples/python/quickstart.py): Python 3, chỉ thư viện chuẩn
- [`examples/sandbox.sh`](examples/sandbox.sh): thử tích hợp bằng sandbox (không gửi tin thật, không trừ ví)

Tài liệu đầy đủ: https://eotp.com.vn/docs/

## Hai loại khoá

| Khoá | Dạng | Dùng để | Gửi bằng |
|---|---|---|---|
| Token tài khoản | `eo_acct_` + 40 ký tự | Quản lý tài khoản: dự án, gửi duyệt, xác minh tên miền, khoá API của dự án, cài đặt, thành viên, xem ví | `Authorization: Bearer eo_acct_…` |
| API key + API secret của dự án | `eo_live_` + 16 ký tự, `eo_sec_` + 32 ký tự | Gửi và kiểm mã OTP cho một dự án | `X-Api-Key` + `X-Api-Secret` |

URL gốc: `https://eotp.com.vn/api/v1`

Giữ cả hai trên máy chủ của bạn (biến môi trường hoặc kho bí mật). Không đưa vào app điện thoại, JavaScript trên trình duyệt hay kho mã công khai.

## Lấy token tài khoản

1. Đăng nhập https://eotp.com.vn, mở **Hồ sơ ▸ Token tài khoản** (https://eotp.com.vn/app/profile#tokens).
2. Chọn **Bật token tài khoản**. Token mặc định đang tắt.
3. Sao chép token ngay: token chỉ hiện một lần.

Mỗi tài khoản có một token tài khoản. **Tạo lại token** cấp token mới và token cũ ngừng hoạt động ngay; **Tắt token tài khoản** thu hồi token. Đổi mật khẩu cũng tắt token.

```bash
export EOTP_ACCOUNT_TOKEN='eo_acct_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX'
```

## Bắt đầu nhanh (curl)

Trọn luồng, từ dự án mới tới mã OTP đầu tiên được kiểm. Mỗi bước có lời gọi và phần chính của phản hồi.

```bash
BASE=https://eotp.com.vn/api/v1
AUTH="Authorization: Bearer $EOTP_ACCOUNT_TOKEN"
JSON="Content-Type: application/json"
```

**1. Đọc tài khoản**

```bash
curl -s "$BASE/account" -H "$AUTH"
# {"ok":true,"account":{"id":12,"email":"you@example.com","phone_verified":false,...},"wallets":[...],"free_pack":null,...}
```

**2. Xác minh số điện thoại.** Xác minh số điện thoại trước khi tạo dự án. eOTP gửi mã 6 số tới số điện thoại của tài khoản; gửi mã đó vào `/account/phone/verify`. Bỏ qua bước này khi `account.phone_verified` đã là `true`.

```bash
curl -s -X POST "$BASE/account/phone/otp" -H "$AUTH"
# {"ok":true,"phone":"+849*****678","channel":"zalo","retry_in":60}

curl -s -X POST "$BASE/account/phone/verify" -H "$AUTH" -H "$JSON" -d '{"code":"123456"}'
# {"ok":true,"phone_verified":true}
```

**3. Tạo dự án** (`web` kèm `domain`, hoặc `android` / `ios` kèm `store_url`). Mô tả nêu sản phẩm của bạn là gì và dùng OTP thế nào (50 đến 5000 ký tự).

```bash
curl -s -X POST "$BASE/account/projects" -H "$AUTH" -H "$JSON" -d '{
  "type": "web",
  "name": "Example Shop",
  "description": "Online store for handmade goods. We send a one-time code when a customer signs up and when they log in from a new device.",
  "domain": "example.com",
  "privacy_url": "https://example.com/privacy",
  "terms_url": "https://example.com/terms"
}'
# {"ok":true,"project":{"id":12,"code":"PRJ-7K3M9Q","status":"draft",...}}
# Số điện thoại chưa xác minh: 403 {"ok":false,"error":"phone_not_verified","reason":"project_create","detail":"Verify your phone number before creating a project: POST /api/v1/account/phone/otp, then POST /api/v1/account/phone/verify.",...}
```

Dùng `id` (số) hoặc `code` làm `{ref}` ở các lời gọi sau.

**4. Đặt liên kết chính sách** (bỏ qua được nếu đã gửi lúc tạo; chỉ khi `draft` hoặc `rejected`)

```bash
curl -s -X PUT "$BASE/account/projects/PRJ-7K3M9Q/policy" -H "$AUTH" -H "$JSON" \
  -d '{"privacy_url":"https://example.com/privacy","terms_url":"https://example.com/terms"}'
```

**5. Xác minh bạn sở hữu tên miền.** Đọc hướng dẫn, rồi đặt bản ghi DNS TXT hoặc tệp xác minh.

```bash
curl -s "$BASE/account/projects/PRJ-7K3M9Q/verification" -H "$AUTH"
# "dns":  {"type":"TXT","name":"_easyotp.example.com","value":"easyotp-verify=..."}
# "file": {"urls":["https://example.com/.well-known/eotp-verify.txt", ...],"body":"easyotp-verify=...\n"}

curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/verify" -H "$AUTH"
# {"ok":true,"verified":true,"method":"dns_txt",...}
# Chưa thấy: "verified":false kèm "detail" và "retry_in" (số giây trước lần kiểm kế)
```

**6. Gửi duyệt.** Mặc định AI rà soát ngay (lời gọi có thể mất 25 đến 45 giây). Gửi `{"wait": false}` để trả về ngay và đọc kết quả sau.

```bash
curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/submit" -H "$AUTH" -H "$JSON" -d '{"wait":true}'
# {"ok":true,"project":{...},"review":{"ran":true,"status":"approved","reasons":[]}}
# Thiếu điều kiện: 409 {"error":"requirements","items":[{"key":"ownership","ok":false,"label":"Verify domain ownership"}]}
```

**7. Đọc kết quả**

```bash
curl -s "$BASE/account/projects/PRJ-7K3M9Q" -H "$AUTH"
# "project":{"status":"approved"|"pending_review"|"manual_review"|"rejected",...}
# "review":{"status":"rejected","reasons":["Missing pricing page"],...}
```

**8. Nộp lại sau khi bị từ chối.** Chỉ gửi phần đã đổi; `wait` dùng như khi gửi duyệt. Gửi duyệt và nộp lại dùng chung mức 3 lần / 24 giờ / dự án.

```bash
curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/resubmit" -H "$AUTH" -H "$JSON" \
  -d '{"description":"Online store for handmade goods. Customers receive a one-time code at sign up and at checkout. Pricing: https://example.com/pricing"}'
```

**9. Lấy API key và API secret của dự án** (dự án đã duyệt). Secret chỉ có trong phản hồi này. Dự án đã có khoá thì lời gọi này cấp **secret mới** và secret cũ ngừng hoạt động ngay.

```bash
curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/api_credentials" -H "$AUTH"
# {"ok":true,"api_key":"eo_live_XXXXXXXXXXXXXXXX","api_secret":"eo_sec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX","rotated":false,...}

export EOTP_API_KEY='eo_live_XXXXXXXXXXXXXXXX'
export EOTP_API_SECRET='eo_sec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX'
```

**10. Gửi mã OTP đầu tiên.** Dùng số dạng E.164. Thêm "sandbox": true vào lời gọi để thử: không gửi tin thật, không trừ ví. Nạp ví khi bạn muốn gửi OTP thật.

```bash
# Sandbox: mã trả về ở sandbox_code
curl -s -X POST "$BASE/otp/send" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"phone":"+15550100","sandbox":true}'
# {"ok":true,"request_id":"…","status":"sent","cost":0,"currency":"USD","sandbox":true,"sandbox_code":"482913",...}

# OTP thật: trừ ví
curl -s -X POST "$BASE/otp/send" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"phone":"+15550100"}'
# {"ok":true,"request_id":"3f9a1c0e8b7d4a26b5e0c9d18f2a7b64","status":"queued","expires_in":300,"cost":5,"currency":"USD",...}
# Ví không đủ tiền: 402 {"ok":false,"error":"insufficient_balance","reason":"top_up_required","message_vi":"Ví không đủ tiền để gửi OTP thật. Nạp ví để gửi; muốn thử tích hợp thì thêm \"sandbox\": true (không gửi tin thật, không trừ ví).","currency":"USD","balance":0,"cost":5,...}
```

**11. Kiểm mã người dùng nhập**

```bash
curl -s -X POST "$BASE/otp/verify" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"request_id":"3f9a1c0e8b7d4a26b5e0c9d18f2a7b64","code":"123456"}'
# {"ok":true,"verified":true}
# Sai mã: 400 {"ok":false,"error":"wrong_code","attempts_left":4}
```

Chạy cùng luồng bằng các tệp trong [`examples/`](examples/):

```bash
export EOTP_ACCOUNT_TOKEN='eo_acct_…'
export EOTP_DOMAIN='example.com'
bash examples/quickstart.sh                 # tài khoản, dự án, chính sách, xác minh (không gửi duyệt)
bash examples/quickstart.sh --project PRJ-7K3M9Q --submit --credentials --send-to +15550100
bash examples/quickstart.sh --help
```

`--credentials` lưu API key và API secret vào `.env` (quyền 600, không ghi đè; `.env` nằm trong `.gitignore`). Không có `--submit` thì các tệp ví dụ không gửi duyệt dự án.

## Endpoint

Mọi endpoint tài khoản dùng `Authorization: Bearer eo_acct_…`. `{ref}` là id hoặc mã dự án (`PRJ-XXXXXX`); `{id}` là id thành viên.

### Tài khoản

| Phương thức | Đường | Mô tả |
|---|---|---|
| GET | `/account` | Hồ sơ, ví, gói tặng (`null` khi tài khoản không có gói) và lượng đã dùng |
| POST | `/account/phone/otp` | Gửi mã 6 số tới số điện thoại của tài khoản |
| POST | `/account/phone/verify` | Xác minh số điện thoại của tài khoản bằng mã đó (`code`) |
| PATCH | `/account` | Đổi `full_name` (email, số điện thoại, mật khẩu đổi trên cổng) |
| PUT | `/account/currency` | Chọn loại tiền của ví đang dùng |
| POST | `/account/tier3_requests` | Yêu cầu gói UNLIMITED |

### Ví

| Phương thức | Đường | Mô tả |
|---|---|---|
| GET | `/account/wallet` | Số dư các ví và cảnh báo số dư thấp |
| GET | `/account/wallet/transactions` | Giao dịch ví (`from`, `to`, `page`, `per_page`) |
| PUT | `/account/wallet/low_balance_alert` | Bật / tắt cảnh báo số dư thấp |
| GET | `/account/topups` | Lệnh nạp tiền (chỉ đọc) |
| POST | `/account/topups` | Luôn `403 topup_not_allowed`: nạp tiền thực hiện trên cổng eOTP |
| POST | `/account/promo/check` | Luôn `403 topup_not_allowed`: nạp tiền thực hiện trên cổng eOTP |

### Dự án

| Phương thức | Đường | Mô tả |
|---|---|---|
| GET | `/account/projects` | Danh sách dự án |
| POST | `/account/projects` | Tạo dự án (nháp; cần số điện thoại đã xác minh) |
| GET | `/account/projects/{ref}` | Dự án kèm điều kiện, kết quả duyệt, xác minh, cài đặt, lượng dùng |
| POST | `/account/projects/{ref}/submit` | Gửi duyệt dự án nháp (`wait`) |
| POST | `/account/projects/{ref}/resubmit` | Nộp lại dự án bị từ chối |
| POST | `/account/projects/{ref}/manual_review_request` | Đề nghị đội eOTP duyệt tay |
| PUT | `/account/projects/{ref}/policy` | Đặt liên kết chính sách quyền riêng tư và điều khoản |
| POST | `/account/projects/{ref}/domain_from_store` | App: đọc website nhà phát triển từ trang cửa hàng |
| GET | `/account/projects/{ref}/verification` | Hướng dẫn và trạng thái xác minh tên miền |
| POST | `/account/projects/{ref}/verify` | Kiểm xác minh tên miền ngay |
| PATCH | `/account/projects/{ref}/settings` | Đổi cài đặt gửi (đã duyệt) |
| POST | `/account/projects/{ref}/api_credentials` | Lấy API key và API secret mới (đã duyệt) |
| POST | `/account/projects/{ref}/api_key/rotate` | Thay API key (đã duyệt) |
| PUT | `/account/projects/{ref}/test_mode` | Bật / tắt chế độ thử (đã duyệt) |
| PUT | `/account/projects/{ref}/embed` | Chọn kiểu nút nhúng (đã duyệt) |
| PUT | `/account/projects/{ref}/integration_mode` | Web: `popup` hoặc `button` (đã duyệt) |
| GET | `/account/projects/{ref}/callback_secret` | Khoá kiểm chữ ký callback (đã duyệt) |
| GET | `/account/projects/{ref}/logs` | Nhật ký yêu cầu OTP, JSON hoặc CSV (đã duyệt) |

### Thành viên

| Phương thức | Đường | Mô tả |
|---|---|---|
| GET | `/account/members` | Thành viên và lời mời đang chờ |
| POST | `/account/members` | Mời thành viên vai `read` (vai `edit` cấp trong cổng eOTP) |
| POST | `/account/members/{id}/resend` | Gửi lại lời mời đang chờ |
| PATCH | `/account/members/{id}` | Đổi vai thành viên |
| DELETE | `/account/members/{id}` | Gỡ thành viên hoặc huỷ lời mời |
| GET | `/account/activity` | Nhật ký hoạt động của tài khoản |

### OTP

Các endpoint này dùng khoá của dự án `X-Api-Key` + `X-Api-Secret` (hoặc `Authorization: Bearer <api_key>:<api_secret>`). `/pricing` không cần khoá.

| Phương thức | Đường | Mô tả |
|---|---|---|
| POST | `/otp/send` | Gửi mã OTP tới một số điện thoại |
| POST | `/otp/verify` | Kiểm mã người dùng nhập |
| GET | `/otp/status` | Trạng thái gửi của một yêu cầu (`request_id`) |
| GET | `/project` | Dự án của API key: trạng thái, gói, lượng dùng, số dư ví |
| GET | `/pricing` | Bảng giá công khai, các gói và các nước được hỗ trợ |

### Kênh gửi

`channel` của `POST /otp/send` (và `default_channel` trong cài đặt dự án) nhận một trong 16 chế độ:

- một kênh: `zalo`, `sms`, `voice` (cuộc gọi đọc mã; chỉ mã số)
- `both` (gửi cả Zalo và SMS) và `zalo_then_sms`
- thứ tự tự xếp gồm 2–3 kênh khác nhau nối bằng `_then_`: `zalo_then_voice`, `voice_then_sms`, `voice_then_zalo`, `sms_then_zalo`, `sms_then_voice`, `zalo_then_voice_then_sms`, `zalo_then_sms_then_voice`, `voice_then_zalo_then_sms`, `voice_then_sms_then_zalo`, `sms_then_zalo_then_voice`, `sms_then_voice_then_zalo`

Ở thứ tự tự xếp, kênh nào không tới được máy thì kênh kế tiếp gửi lại đúng mã đó. Ví giữ giá mọi bước lúc gửi và hoàn giá các bước không gửi hoặc gửi lỗi. `sent_channels` liệt kê các kênh đã gửi tới lúc đó. Các chế độ dự án của bạn dùng được ngay lúc này (theo gói, nước, kiểu mã) nằm ở `settings.channels_allowed` của `GET /account/projects/{ref}`. Giá từng kênh: `GET /api/v1/pricing`.

Mỗi yêu cầu chỉ có một lần gọi webhook, kể cả chế độ tự xếp: `sent_channels` trong webhook là ảnh chụp lúc gửi webhook. Trạng thái cuối đọc bằng `GET /otp/status`.

### Sandbox

Thêm `"sandbox": true` vào `POST /otp/send` để thử tích hợp: không gửi tin thật, không trừ ví, không tính vào hạn mức gói, mã trả về ở `sandbox_code` (chỉ khi gọi bằng `X-Api-Key` + `X-Api-Secret`). `sandbox_result` chọn kết quả: `delivered` (mặc định), `fallback` (bước đầu lỗi, bước hai tới máy) hoặc `failed` (mọi bước đều lỗi; `verify` trả `404 not_found`).

```bash
curl -s -X POST "$BASE/otp/send" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"phone":"+84912345678","channel":"zalo_then_voice_then_sms","sandbox":true,"sandbox_result":"fallback"}'
# {"ok":true,"request_id":"…","status":"sent","channel":"zalo_then_voice_then_sms","sent_channels":["zalo","voice"],"cost":0,"sandbox":true,"sandbox_code":"482913",...}
```

Mỗi dự án có một số lượt sandbox mỗi ngày; dùng hết thì API trả `429 daily_quota_exceeded` kèm `"reason": "sandbox_limit"` và `retry_after`. Nhật ký yêu cầu lọc bằng `sandbox=all|only|exclude`. Trọn luồng: `bash examples/sandbox.sh --channel voice_then_sms --result fallback`.

### Gói TESTER

Sandbox miễn phí · gửi thật trừ ví theo tin · tối đa 100 OTP / tháng, 20 OTP / ngày

- Gửi thật khi ví không đủ tiền sẽ trả 402 `insufficient_balance`; nạp ví để gửi. Phản hồi kèm `"reason": "top_up_required"`; thêm `"sandbox": true` để thử tiếp, không mất phí.
- Gói TESTER gửi thật tối đa 100 OTP / tháng và 20 OTP / ngày. Xác nhận tích hợp SDK hoặc Iframe để lên DEVELOPER. Chạm hạn mức thì lời gọi gửi thật trả `429 quota_exceeded` (tháng, tính lại lúc 00:00 UTC ngày 1) hoặc `429 daily_quota_exceeded` (ngày) kèm `message_en` / `message_vi`. Lượt sandbox không tính.
- `free_pack` ở `GET /account` và `free_total` / `free_left` ở `GET /project` là `null` khi tài khoản không có gói tặng. Gói tặng đã bắt đầu thì dùng tiếp tới khi hết tin hoặc hết hạn; sau đó `402 insufficient_balance` kèm `"reason": "free_pack_ended"` và `free_ended` (`used_up` hoặc `expired`).
- Giá trị hiện tại của gói TESTER nằm ở `tiers["1"]` của `GET /api/v1/pricing`: `free_mode` = `none`, `sandbox` = `true`, `monthly_quota`, `daily_quota`.
- So sánh gói bằng `tier` (số); `tier_name` chỉ để hiển thị.
- 18/12/2026 — gói FREE đổi tên thành TESTER; `tier_name` / `tiers["1"].name` trả `TESTER`; hạn mức và giá không đổi.

## Quy ước

- Thân yêu cầu là JSON (`Content-Type: application/json`). Phản hồi là JSON.
- Thành công: `{"ok": true, ...}`. Lỗi: `{"ok": false, "error": "<mã>", "message": "<câu>", ...}`.
- Rẽ nhánh theo mã máy `error` (và `reason` nếu có). `message` chỉ để ghi nhật ký; câu chữ và ngôn ngữ có thể đổi:
  - API tài khoản (`/account…`) và `/pricing`: `message` là tiếng Anh.
  - API OTP (`/otp/*`, `/project`): lỗi xác thực, phương thức, giới hạn tần suất, thân JSON, số điện thoại và `sandbox` trả tiếng Anh; lỗi khi gửi, kiểm hoặc tra mã (ví dụ `insufficient_balance`, `quota_exceeded`, `send_failed`, `unavailable`, `wrong_code`, `expired`, `not_found`, `invalid_channel`, `invalid_callback_url`) trả tiếng Việt.
- Câu tiếng Anh để hiện cho người dùng: `message_en` (API OTP: 402 `top_up_required` / `free_pack_ended`, 429 hạn mức gói TESTER, luôn đi cùng `message_vi`) hoặc `detail` (API tài khoản, một số lỗi dự án như 403 `phone_not_verified`). Không có hai trường này thì tự hiện câu của mình theo mã `error`.
- Mốc thời gian là Unix giây (UTC).
- Tiền là số nguyên ở đơn vị nhỏ nhất của loại tiền trong ví (ví dụ cent), luôn kèm trường `currency`. Mỗi loại tiền là một ví riêng.
- Giá và hạn mức gói thay đổi theo thời gian: đọc từ `GET /api/v1/pricing` hoặc trang giá thay vì viết cứng.

## Mã lỗi

### API tài khoản

| HTTP | `error` | Ý nghĩa |
|---|---|---|
| 400 | `bad_request` | Thân không phải JSON hợp lệ |
| 400 | `invalid_email`, `invalid_role` | Email hoặc vai thành viên không hợp lệ |
| 401 | `invalid_token` | Token tài khoản thiếu, sai, đã tắt hoặc đã tạo lại |
| 403 | `account_not_active` | Tài khoản bị khoá hoặc đã xoá |
| 400 | `wrong_code` | Sai mã xác minh số điện thoại; xem `attempts_left` |
| 403 | `email_not_verified` | Xác minh email trên cổng trước |
| 403 | `phone_not_verified` | Xác minh số điện thoại của tài khoản trước (`POST /account/phone/otp` rồi `POST /account/phone/verify`); cần có trước khi tạo dự án, xem `detail` |
| 403 | `topup_not_allowed` | Nạp tiền thực hiện trên cổng eOTP |
| 403 | `project_locked` | Dự án bị eOTP khoá |
| 403 | `forbidden` | Tài khoản chưa đủ cấp (xem `required_tier`) |
| 404 | `not_found` | Đường lạ, hoặc dự án / thành viên không tồn tại hay thuộc tài khoản khác |
| 405 | `method_not_allowed` | Sai phương thức; xem header `Allow` |
| 409 | `project_not_approved` | Dự án phải được duyệt trước |
| 409 | `requirements` | Chưa đủ điều kiện gửi duyệt; xem `items` |
| 409 | `bad_status`, `not_rejected` | Không làm được ở trạng thái hiện tại của dự án (xem `status`) |
| 409 | `duplicate_project`, `identifier_blocked`, `already_claimed`, `claimed_by_other`, `project_limit` | Website hoặc app không đăng ký được như yêu cầu |
| 409 | `domain_locked`, `no_domain`, `no_key` | Trạng thái tên miền hoặc khoá chưa cho phép |
| 409 | `self_invite`, `already_member`, `already_pending` | Thành viên hoặc yêu cầu đã có |
| 409 | `already_verified`, `phone_exists`, `phone_verify_disabled` | Số điện thoại đã xác minh, đã được tài khoản khác xác minh, hoặc dịch vụ đang tắt xác minh số |
| 410 | `expired` | Mã xác minh số điện thoại đã hết hạn; xin mã mới |
| 422 | `invalid_input` | Trường không hợp lệ; xem `fields` |
| 422 | `store_domain_not_found`, `invalid_style`, `style_disabled`, `invalid_mode`, `not_web` | Giá trị không hợp với dự án này |
| 429 | `too_many_submits`, `too_many`, `too_fast`, `invite_limited`, `rate_limited`, `auth_rate_limited`, `phone_limit`, `ip_limit`, `too_many_attempts` | Thử lại sau `retry_in` giây |
| 500 | `server_error` | Lỗi hệ thống; thử lại sau |
| 503 | `rate_limit_unavailable` | Tạm thời chưa sẵn sàng; thử lại sau ít giây |

### API OTP

| HTTP | `error` | Ý nghĩa |
|---|---|---|
| 400 | `invalid_phone` | Số điện thoại không hợp lệ (xem `reason`) |
| 400 | `country_not_supported`, `channel_not_supported_in_country` | Nước của số nhận chưa mở hoặc tạm chưa có kênh |
| 400 | `invalid_channel`, `invalid_callback_url` | `channel` (kênh lạ, lặp kênh, hoặc `voice` cho dự án mã chữ) hoặc `callback_url` không hợp lệ |
| 400 | `bad_request` | Thân không phải JSON hợp lệ, hoặc `sandbox` / `sandbox_result` sai kiểu |
| 400 | `wrong_code` | Sai mã; xem `attempts_left` |
| 401 | `invalid_api_key`, `invalid_api_secret`, `legacy_auth_expired` | Kiểm `X-Api-Key` và `X-Api-Secret` |
| 402 | `insufficient_balance` | Số dư ví không đủ; nạp tiền trên cổng. `"reason": "top_up_required"`: gói TESTER không có gói tặng, hoặc thêm `"sandbox": true` để thử; `"reason": "free_pack_ended"`: gói tặng đã hết tin hoặc hết hạn (`free_ended`) |
| 403 | `project_not_active` | Dự án chưa duyệt, bị từ chối, tạm ngưng hoặc tài khoản bị khoá |
| 404 | `not_found` | `request_id` không có hoặc thuộc dự án khác |
| 410 | `expired` | Mã hết hạn hoặc đã dùng; gửi mã mới |
| 429 | `too_many_attempts` | Sai 5 lần; gửi mã mới |
| 429 | `quota_exceeded`, `daily_quota_exceeded` | Đã dùng hết hạn mức gói, kể cả gói TESTER (xem `message_vi`); kèm `"reason": "sandbox_limit"`: đã dùng hết lượt sandbox hôm nay (xem `retry_after`) |
| 502 | `send_failed` | Nhà mạng hoặc Zalo không nhận tin; không trừ tiền |
| 503 | `unavailable` | Dịch vụ gửi tạm thời chưa sẵn sàng |

## Nạp tiền

Nạp tiền thực hiện trên cổng eOTP. Token tài khoản đọc được ví, giao dịch và lịch sử nạp, còn `POST /account/topups` và `POST /account/promo/check` luôn trả `403 topup_not_allowed`.

## Liên kết

- Tài liệu API: https://eotp.com.vn/docs/
- Tài liệu API tài khoản: https://eotp.com.vn/docs/#account-api
- Giá: `GET https://eotp.com.vn/api/v1/pricing`

## Giấy phép

Ví dụ và tệp OpenAPI trong kho này phát hành theo [Giấy phép MIT](LICENSE).
