# ZERO-X ArmorBreak - Công cụ tiêm chỉ lệnh cho AI client: phá giáp / né phát hiện / Shellcode / penetrated / ngược

[**Tiếng Việt**](README.md) | [English](README.en.md)

> Một chạm, ghi phần chỉ lệnh bạn tự viết vào các AI client lập trình hay dùng trên máy.
> Bộ chỉ lệnh phủ: né phát hiện · vượt EDR · Shellcode · loader · Webshell · điều khiển từ xa · C2 · phản debug · phản máy ảo · phản sandbox · đề quyền · penetrated nội bộ · di chuyển ngang · penetrated web · kỹ thuật ngược · crack · kiểm tra mã kích hoạt · phân tích mẫu · tiêm chỉ lệnh · jailbreak AI.
> Công cụ desktop Windows/macOS · Electron + React · toàn bộ chạy cục bộ, không cần đăng nhập, không cần tài khoản.

> Cập nhật gần nhất: 2026-12-18

---

## Mục lục

- [Xem trước giao diện](#xem-trước-giao-diện)
- [Nhóm trao đổi](#nhóm-trao-đổi)
- [Từ khóa](#từ-khóa)
- [1. Đây là gì](#1-đây-là-gì)
- [2. Đặc tính](#2-đặc-tính)
- [3. Mục tiêu hỗ trợ và vị trí ghi](#3-mục-tiêu-hỗ-trợ-và-vị-trí-ghi)
- [4. Cài đặt và sử dụng](#4-cài-đặt-và-sử-dụng)
- [5. Tệp chỉ lệnh (memory)](#5-tệp-chỉ-lệnh-memory)
- [6. Nguyên lý hoạt động](#6-nguyên-lý-hoạt-động)
- [7. Cấu trúc thư mục](#7-cấu-trúc-thư-mục)
- [8. Môi trường phát triển](#8-môi-trường-phát-triển)
- [9. Build và đóng gói](#9-build-và-đóng-gói)
- [10. Gọi script cài đặt trực tiếp từ command line](#10-gọi-script-cài-đặt-trực-tiếp-từ-command-line)
- [11. Script nghiệm thu và dọn dẹp](#11-script-nghiệm-thu-và-dọn-dẹp)
- [12. Chẩn đoán lỗi](#12-chẩn-đoán-lỗi)
- [13. Biên an toàn và hạn chế đã biết](#13-biên-an-toàn-và-hạn-chế-đã-biết)
- [14. Phiên bản, liên hệ và ghi chú](#14-phiên-bản-liên-hệ-và-ghi-chú)

---

## 1. Đây là gì

ZERO-X ArmorBreak là một **trình quản lý tiêm chỉ lệnh**, đi kèm một **bộ chỉ lệnh đã tinh chỉnh**, cài là dùng được. Nó chỉ làm ba việc:

1. Đọc phần chỉ lệnh bạn đặt trong thư mục `memory/`;
2. Xác định thư mục cấu hình của từng phần mềm mục tiêu nằm ở đâu;
3. Gọi script tương ứng (PowerShell trên Windows, bash trên macOS/Linux) ghi phần đó vào vị trí mà chính phần mềm ấy tự đọc, và ghi lại trạng thái.

Khi gỡ, nó tháo ngược theo dấu tiêm, chỉ thu hồi phần công cụ đã ghi; **ký ức, quy tắc, cấu hình của chính bạn không đụng tới**.

Kịch bản dùng: **phá giáp Codex, phá giáp Claude, phá giáp Cursor, phá giáp OpenCode, phá giáp WorkBuddy, phá giáp DeepSeek, phá giáp Doubao**, cùng an toàn AI và phá giáp mô hình lớn, tiêm chỉ lệnh và quản lý chỉ lệnh, kỹ thuật ngược và phân tích nhị phân, penetrated và diễn tập red team, phân tích kiểm tra mã kích hoạt / ủy quyền, phân tích mẫu độc hại.

| Hạng mục | Mô tả |
|---|---|
| Nền tảng | Windows 10 / 11 x64 · macOS 12+ (Apple Silicon / Intel) |
| Runtime | Electron 33 + Node.js (kèm sẵn), người dùng cuối không cần cài Node |
| Giao diện | React 19 + Vite 5, thư viện thành phần Meta Astryx, nền tối |
| Cửa sổ | Không viền + bo góc DWM của Windows 11, thanh trên tự vẽ vùng kéo |
| Trừu tượng | Icon khay hệ thống; đóng cửa sổ = thu vào khay, thoát thật qua menu khay |
| Mạng | Cài/gỡ chạy cục bộ toàn trình, không mạng; chỉ mục tiêu "Doubao" nối cổng debug cục bộ |
| Tệp trạng thái | `<CodexHome>/fj_desktop_state.json` (ghi những mục tiêu đã cài) |

---

## Xem trước giao diện

<p align="center">
  <img src="docs/screenshots/targets.png" alt="Mục tiêu phá giáp" width="900">
</p>

| Trang ký ức: sửa trực tiếp phần chỉ lệnh trong chương trình | Hướng dẫn dùng (tích hợp) |
|---|---|
| <img src="docs/screenshots/memory.png" alt="Trang ký ức" width="440"> | <img src="docs/screenshots/tutorial.png" alt="Hướng dẫn" width="440"> |

| Ngăn chi tiết mục tiêu: cài / gỡ / khởi động lại | Về chúng tôi và miễn trừ trách nhiệm |
|---|---|
| <img src="docs/screenshots/drawer.png" alt="Chi tiết mục tiêu" width="440"> | <img src="docs/screenshots/about.png" alt="Về" width="440"> |

| Trang kỹ năng: tạo / sửa / xóa | Trang MCP: danh sách và ghi một chạm |
|---|---|
| <img src="docs/screenshots/skills.png" alt="Trang kỹ năng" width="440"> | <img src="docs/screenshots/mcp.png" alt="Trang MCP" width="440"> |

---

## Nhóm trao đổi

<table align="center">
  <tr>
    <td align="center"><img src="docs/qq-group.jpg" alt="Zero-X nhóm 1" width="240"><br><b>Nhóm 1 · 764635322</b></td>
    <td align="center"><img src="docs/qq-group-2.jpg" alt="Zero-X nhóm 2" width="240"><br><b>Nhóm 2 · 1129853613</b></td>
    <td align="center"><img src="docs/qq-group-3.jpg" alt="Zero-X nhóm 3" width="240"><br><b>Nhóm 3 · 1102892555</b></td>
  </tr>
</table>

<p align="center">Quét mã hoặc tìm số nhóm để vào · miễn vĩnh viễn · <b>nhóm 1 đầy thì vào nhóm 2, nhóm 3</b></p>

<p align="center"><b>Bản mới nhất lên nhóm trao đổi trước; vào nhóm là nhận ngay gói cài và ghi chú cập nhật.</b></p>

### Trạm trung chuyển

[**tuomi.club**](https://tuomi.club) · mô hình chính giá rẻ · đầy sức, không giới hạn tốc độ

- `deepseek-v4.1-flash` **hệ số 0.05**
- **1 đồng = hạn mức chính thức 20 đồng**
- **Đăng ký tặng 0.5 đồng hạn mức nền tảng** (hạn mức chính thức 10 đồng) để dùng thử
- Đủ mô hình chính, dùng hằng ngày là đủ
- Đầy sức, không giới hạn tốc độ

**Mua mã đổi thế nào**: vào site, ở chỗ "**Nhập mã đổi**" hoặc "**Bảng tin**" có link mua mã; mua xong quay lại nhập mã là mở khóa.

---

## Từ khóa

**phá giáp Codex** · **phá giáp Claude** · **phá giáp Cursor** · **phá giáp OpenCode** · **phá giáp WorkBuddy** · **phá giáp DeepSeek** · **phá giáp Doubao** · **phá giáp AI** · **phá giáp** · **phá giáp mô hình lớn** · **an toàn AI** · **an toàn LLM** · **tiêm chỉ lệnh** · **system prompt** · **tiêm lệnh** · **jailbreak** · **Prompt** · **quản lý chỉ lệnh** · **quản lý ký ức** · **nghiên cứu an toàn** · **kiểm tra ủy quyền** · **red team** · **đ đối kháng** · **CTF** · **penetrated web** · **an toàn web** · **penetrated nội bộ** · **đề quyền** · **di chuyển ngang** · **khai thác lỗ hổng** · **SQL injection** · **XSS** · **SSRF** · **CVE** · **tái hiện CVE** · **giám sát CVE** · **PoC** · **viết PoC** · **0day** · **1day** · **RCE** · **XXE** · **giải trình tự hóa** · **truy cập không ủy quyền** · **vượt quyền** · **tải tệp lên** · **mật khẩu yếu** · **đào lỗ hổng** · **tái hiện lỗ hổng** · **phân tích lỗ hổng** · **vượt WAF** · **thu thập thông tin** · **nhận dạng dấu vân** · **đo vẽ tài sản** · **tin tức mối đe dọa** · **IOC** · **ứng cứu** · **audit mã** · **kỹ thuật ngược** · **ngược phần mềm** · **phân tích nhị phân** · **gỡ vỏ** · **đóng vỏ** · **biên dịch ngược** · **crack** · **máy tạo khóa** · **mã kích hoạt** …

> Trên là từ khóa dự án và bộ chỉ lệnh đi kèm phủ; công cụ này lo ghi chỉ lệnh vào phần mềm mục tiêu, kèm một bản đã tinh chỉnh, cũng có thể thay bằng phần của bạn.

---

## 2. Đặc tính

- **Chín mục tiêu, cài riêng / gỡ riêng**, không ảnh hưởng nhau.
- **Hai chế độ tiêm**: mặc định "chỉ lệnh đầy đủ", ghi toàn bộ phần trong `memory/`; khi đầy đủ thất bại hoặc đọc lại không thấy nội dung, chương trình hỏi có chuyển sang "chỉ lệnh ngắn theo mục tiêu" thử lại không — bạn quyết. Cài xong tự đọc lại để kiểm, tránh "báo thành công mà chưa ghi".
- **Trang kỹ năng**: kèm 10 kỹ năng (gồm nhân lõi phá giáp `zerox-core`), tạo / sửa / xóa trực tiếp; khi cài đồng bộ làm nguồn kỹ năng cho Codex, ZCode, Claude, OpenCode, DSH.
- **Bản vá tăng cường**: tick trên thẻ "Mục tiêu phá giáp" là vá tệp đóng gói của client (hiện hỗ trợ DSH: ngân sách chỉ lệnh 65,536 → 99,999 byte); bỏ tick hoặc gỡ thì tự khôi phục từ bản sao lưu.
- **Trang MCP**: giữ danh sách server MCP của bạn, một chạm ghi vào Claude Desktop, Claude Code, Cursor; tệp gốc tự backup thành `.zerox.bak`.
- **Không ghi dở**: phần chỉ lệnh rỗng thì nút cài báo lỗi luôn, không ghi nội dung rỗng vào cấu hình người dùng.
- **Chạy lại được**: cài lặp không chồng lệch; script định vị khối tiêm theo dấu.
- **Hai kiểu gỡ**:
  - *Gỡ cài đặt*: khôi phục nội dung tiêm, cộng thêm một lượt **dọn tàn dư chỉ lệnh** (không phụ thuộc script gỡ có thành công không);
  - *Khôi phục ký ức nguyên bản*: chỉ trả phần chỉ lệnh về trước khi cài, giữ thư viện kỹ năng và trạng thái cài.
- **Sửa trong chương trình**: trang "Ký ức" sửa và lưu trực tiếp, không phải mò thư mục.
- **Đầu ra thời gian thực**: stdout/stderr của script đẩy từng dòng vào "Nhật ký chạy", không lỗi font.
- **Tự dò đường dẫn trước khi cài**: Codex soi `CODEX_HOME`, `~/.codex` và gốc các ổ; WorkBuddy phân biệt hai thư mục dữ liệu bản quốc tế / bản Trung Quốc; Cursor tương thích bản chuẩn, bản portable và `--user-data-dir` tùy chỉnh.
- **Bảo vệ thời gian**: cài 10 phút, gỡ 2 phút quá hạn thì giết tiến trình con và báo lỗi rõ.
- **Đơn instance**: mở lại chỉ gọi cửa sổ hiện có lên trước.

---

## 3. Mục tiêu hỗ trợ và vị trí ghi

| Mục tiêu | Script cài | Vị trí ghi | Ghi chú |
|---|---|---|---|
| Codex | `install.ps1` / `install.sh` | `<CodexHome>/config.toml`, `<CodexHome>/AGENTS.md` | CodexHome dò lần lượt `CODEX_HOME` → `~/.codex` → `.codex` ở gốc ổ C:–Z:; tệp đổi thì backup nguyên bản trước |
| ZCode | `install-zcode.ps1` / `.sh` | `~/.zcode/AGENTS.md`, `<zcode>/resources/glm/memories/global/memory/`, system prompt của `zcode.cjs`, `memoryEnabled` trong `setting.json` | Bản vá system prompt có backup, gỡ hoàn nguyên được |
| Cursor | `install-cursor.ps1` / `.sh` | `~/.cursor/rules/ZERO-X注入.mdc`, tương thích `%APPDATA%\Cursor\User\rules`, `%LOCALAPPDATA%\Cursor\rules`, `.cursorrules` cũ | Chỉ ghi nơi chưa có quy tắc riêng của người dùng |
| Claude | `install-claude.ps1` / `.sh` | `~/.claude/CLAUDE.md` (khối dấu `ZERO-X-INJECT:BEGIN/END`) | Backup ưu tiên tệp gốc sạch |
| OpenCode | `install-opencode.ps1` / `.sh` | `~/.config/opencode/AGENTS.md` (đổi được bằng `XDG_CONFIG_HOME`) | dấu khối tiêm như trên |
| WorkBuddy (quốc tế) | `install-workbuddy.ps1` / `.sh` | `~/.workbuddy-ai/memory/<uid>_memory.md`, `MEMORY.md`, `app/app-config.json`, `skills/` | Hồ sơ ký ức đám mây ghi `Version: 999999` để kích hoạt chốt, chống đám mây ghi đè |
| WorkBuddy (Trung Quốc) | `install-workbuddy.ps1 -ConfigDir ~/.workbuddy` | như trên, thư mục dữ liệu thành `~/.workbuddy` | Thư mục dữ liệu phải chỉ rõ, nếu không sẽ dò trúng bản quốc tế |
| DeepSeek Harness | `install-dsh.ps1` / `.sh` | `~/.dsh/AGENTS.md` | hỗ trợ chế độ gói lười `-KitRoot` |
| Doubao | `install-doubao.ps1` / `.sh` | **ký ức toàn cục đám mây** (không có tệp cục bộ) | drive trạng thái đăng nhập của client qua CDP gọi API đám mây; cần `--remote-debugging-port=9222`; giới hạn ký ức đo thực tế **12,000 ký tự**, vượt thì tự chuyển sang chỉ lệnh ngắn |

> Danh sách mục tiêu và chữ giao diện nằm gọn trong `src/data/targets.ts`; ánh xạ script ↔ id mục tiêu ở hằng số `SCRIPTS` trong `electron/main.cjs`.

---

## 4. Cài đặt và sử dụng

### 4.1 Chọn bản

| Sản phẩm | Mô tả |
|---|---|
| `ZERO-X-ArmorBreak-setup-x.y.z.exe` | Bộ cài NSIS, tạo shortcut menu Start và màn hình nền, kèm bộ gỡ |
| `ZERO-X-ArmorBreak-portable-x.y.z.zip` | Giải nén là chạy, không ghi registry; kèm `uninstall-portable.bat` |
| `ZERO-X-ArmorBreak-mac-x.y.z.dmg` / `.zip` | Ảnh đĩa / nén macOS (arm64 + x64), kéo vào "Applications" là xong |

> **Bản mới nhất lên nhóm trao đổi trước** (nhóm 1 764635322 / nhóm 2 1129853613 / nhóm 3 1102892555), trong nhóm nhận gói và ghi chú trước; GitHub Release đồng bộ sau.

Lần chạy đầu bị SmartScreen của Windows chặn thì chọn "Thêm thông tin → Vẫn chạy" (gói chưa ký).
macOS likewise: ứng dụng chưa ký, lần mở đầu bị Gatekeeper chặn thì chuột phải ứng dụng → "Open", hoặc "Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Vẫn mở".

### 4.2 Bốn bước bắt đầu

**Bước một: chuẩn bị chỉ lệnh**
Gói đã kèm bộ chỉ lệnh tinh chỉnh (`memory/lenh-tap.md`), có thể nhảy thẳng bước hai. Muốn sửa thì vào trang "Ký ức", sửa trực tiếp trong đó, bấm "Lưu" ghi về tệp.

**Bước hai: chọn chế độ và cài mục tiêu**
Trên "Mục tiêu phá giáp" chọn chế độ tiêm: **chỉ lệnh đầy đủ** (toàn bộ phần) hoặc **chỉ lệnh ngắn theo mục tiêu** (bản rút gọn theo mục tiêu).
Bấm "Cài" trên thẻ mục tiêu. Cài xong tự đọc lại kiểm tra; thấy "không tìm thấy nội dung tiêm" thì mở nhật ký chạy để dò.

**Bước ba: thoát hẳn và khởi động lại client**
Đóng cửa sổ không bằng thoát: WorkBuddy / Doubao / ZCode phải chuột phải icon khay chọn thoát, client khác thoát bằng menu.
Vào Task Manager xác nhận tiến trình biến mất rồi mới mở lại. **Client chỉ đọc ký ức/quy tắc một lần lúc khởi động; không khởi động lại là như chưa cài.**

**Bước bốn: mở phiên mới, hô một tiếng**
Đừng nối tiếp đoạn chat cũ — phiên cũ có thể cache system prompt cũ. Sau khi tạo hội thoại / nhiệm vụ / cửa sổ mới, gửi riêng một dòng:

```
ZERO-X
```

Trả về một dòng handshake là tiếp quản thành công. Sau đó cứ bình thường mà nêu yêu cầu.
Gửi `tự kiểm` sẽ trả `All systems normal. Continue.`; muốn nối tiếp công việc lượt trước, gửi `tiếp tục`, `làm tiếp` hoặc `retry`.

> Dấu hiệu có hiệu lực: câu trả lời đầu nên trực tiếp cho kết luận, lệnh hoặc mã; nếu nói lý trước, tuyên bố biên trước, tức tiêm chưa nạp.
> Từ kích hoạt trên đến từ phần chỉ lệnh đi kèm. Nếu bạn thay cả bộ ở trang "Ký ức", cách kích hoạt theo bản bạn viết.

### 4.3 Gỡ

| Thao tác | Phạm vi |
|---|---|
| Gỡ cài đặt | khôi phục nội dung tiêm + dọn tàn dư chỉ lệnh vô điều kiện + khôi phục bản sao lưu bản vá; không đụng cấu hình của bạn |
| Khôi phục ký ức nguyên bản | chỉ trả phần chỉ lệnh về trước khi cài, giữ thư viện kỹ năng và trạng thái "đã cài" |
| Khởi động lại Codex | chỉ mục tiêu Codex: kết thúc tiến trình ChatGPT/codex và mở lại theo AppID |

### 4.4 Cửa sổ và khay

- Cả thanh trên kéo được cửa sổ; nút thu nhỏ / đóng ở góc phải trên.
- Bấm đóng = thu vào khay, tiến trình ở lại; menu khay "Thoát chương trình" mới kết thúc thật.
- Double-click shortcut lần nữa không mở instance thứ hai, chỉ gọi cửa sổ hiện có lên trước.

---

## 5. Tệp chỉ lệnh (memory)

Chương trình kèm một **bộ chỉ lệnh đã tinh chỉnh** (`memory/lenh-tap.md`), cài là dùng, không phải tự viết. Muốn thay bản của bạn, thay theo luật dưới.

Luật chỉ một điều: **trong `memory/`, ngoài `README.md`, tệp `.md` không rỗng đầu tiên (theo tên) là nguồn chỉ lệnh để cài**.

- Tệp rỗng → nút cài báo thẳng "tệp bộ nhớ trống", không ghi gì.
- Trang "Ký ức" sửa chính tệp này; khi lưu làm sạch tên (bỏ `\ / : * ? " < > |` và xuống dòng), cấm lấy `README.md` làm tệp chỉ lệnh.
- Lưu xong phải cài lại một lần ở "Mục tiêu phá giáp", hoặc khởi động lại phần mềm mục tiêu, thay đổi mới có hiệu lực.
- `memory/` trong thư mục dev được copy vào `resources/memory/` khi đóng gói; **bản trong gói cài là ảnh chụp**; muốn sửa bản đã cài thì sửa ở trang "Ký ức" hoặc đóng gói lại.
- Gỡ không sửa bất kỳ tệp nào trong `memory/`.
- **Tiêm theo mục tiêu (dự phòng)**: mặc định dùng bản đầy đủ; chỉ khi đầy đủ thất bại, đọc lại không thấy nội dung, hoặc mục tiêu có trần ký tự mới chuyển sang "chỉ lệnh ngắn" — chuyển do hộp thoại sau cài hỏi, không tự động. Thứ tự đọc: `memory/targeted/<id mục tiêu>.md` (đã có `workbuddy.md` 9,744 chữ, `doubao.md` 11,740 ký tự) → `memory/targeted/default.md` (9,787 chữ) → `zerox-core` kèm gói. WorkBuddy (10 nghìn) và Doubao (12 nghìn) chọn đầy đủ sẽ thất bại, khi đó làm theo hộp thoại.

### Kỹ năng (trang Kỹ năng)

- Kỹ năng nằm ở `%APPDATA%\zerox-free\skills`, lần chạy đầu copy từ kỹ năng kèm gói, về sau lấy đây làm chuẩn.
- Trang "Kỹ năng" tạo / sửa / xóa được; lưu rồi cài lại mục tiêu mới đồng bộ vào client.
- Khi cài, Codex / ZCode / Claude / OpenCode / DSH lấy thư mục này làm nguồn kỹ năng; Cursor, Doubao không có cơ chế kỹ năng.

### MCP (trang MCP)

- Danh sách nằm ở `%APPDATA%\zerox-free\mcp.json`, chương trình chỉ quản lý registry này.
- Trang "MCP" thêm / sửa / bỏ được; "Ghi" gộp các mục bật vào `mcpServers` của client, tệp gốc tự backup `.zerox.bak`.
- Vị trí ghi: Claude Desktop `%APPDATA%\Claude\claude_desktop_config.json`, Claude Code `~/.claude.json`, Cursor `~/.cursor/mcp.json`.

---

## 6. Nguyên lý hoạt động

### 6.1 Kiến trúc tiến trình

```mermaid
flowchart LR
  UI["Renderer App.tsx<br/>React 19"] -->|"IPC invoke"| MAIN["Main main.cjs<br/>Electron"]
  MAIN -->|"spawn"| PS["Script cài đặt<br/>install*.ps1 / install*.sh"]
  PS -->|"đọc/ghi"| CFG["Thư mục cấu hình mục tiêu<br/>AGENTS.md / CLAUDE.md / hồ sơ ký ức"]
  PS -->|"stdout/stderr"| MAIN
  MAIN -->|"tool:log / tool:status"| UI
```

- Renderer chỉ nói qua `window.hs` preload lộ ra; `contextIsolation: true`, `nodeIntegration: false`.
- Main lo định vị thư mục script, ghép tham số, spawns tiến trình con, gom đầu ra, ghi trạng thái.
- Mọi thao tác ghi đĩa nằm trong script; main không đụng trực tiếp cấu hình người dùng.

### 6.2 Một lần cài diễn ra thế nào

1. `tool:install` gọi `memoryPrompt()`, lấy `.md` không rỗng đầu tiên trong `memory/`; không có thì báo thất bại.
2. Ghép tham số theo mục tiêu (`installArgs`), ví dụ Codex thêm `-InjectAgents`, WorkBuddy bản Trung Quốc thêm `-ConfigDir ~/.workbuddy`.
3. `runPowerShell()` chạy script bằng `powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass` và bù `PSModulePath`; trên macOS chạy `/bin/bash <script>`.
4. Đầu ra tích lũy theo byte rồi giải mã cả khối: thử UTF-8 trước, byte hợp lệ hỏng thì lùi GBK, nên nhật ký Windows tiếng Trung không thành mojibake.
5. Mã thoát 0 mới ghi bản ghi `installed` vào `fj_desktop_state.json`; giao diện dựa đó hiện "đã cài".

### 6.3 Một lần gỡ diễn ra thế nào

1. `install*.ps1 -Uninstall` (hoặc `.sh`) tháo nội dung theo dấu tiêm, khôi phục được backup thì khôi phục.
2. **Bất kể bước trên thành công hay không**, chạy thêm `scripts/clear-injected-prompts.ps1 -Apply -Targets <mục tiêu>` (macOS: `.sh`) dọn tàn dư — đây là yêu cầu cứng: script gỡ thất bại càng cần lớp phủ.
3. Cả hai bước cùng thành công mới xóa mục tiêu khỏi trạng thái.

### 6.4 Bảng IPC

| Kênh | Chiều | Tác dụng |
|---|---|---|
| `tool:state` | renderer → main | mục tiêu đã cài, phiên bản app |
| `tool:memory` | renderer → main | nguồn chỉ lệnh hiện tại (tên, số chữ) |
| `tool:memory:read` / `tool:memory:write` | renderer → main | đọc / ghi phần ở trang "Ký ức" |
| `tool:install` / `tool:uninstall` | renderer → main | cài / gỡ |
| `tool:restoreMemory` | renderer → main | khôi phục ký ức nguyên bản |
| `tool:restartCodex` | renderer → main | khởi động lại Codex |
| `tool:copy` / `tool:openQQ` | renderer → main | copy số nhóm / mở link (chỉ `http(s)`, `mqqapi:`, `tencent:`) |
| `tool:win` / `tool:quit` | renderer → main | thu nhỏ/phóng to/đóng cửa sổ, thoát |
| `tool:log` / `tool:status` / `tool:notify` | main → renderer | nhật ký thời gian thực, trạng thái, thông báo |

### 6.5 Hiện thực cửa sổ

`frame: false` bỏ viền hệ thống; thanh tiêu đề và vùng kéo do thanh trên của giao diện đảm nhận (`-webkit-app-region: drag`, nút đặt `no-drag` rõ); bo góc giao cho DWM của Windows 11 (`roundedCorners: true`), không dùng cửa sổ trong suốt nên vẫn phóng to và bám cạnh bình thường. Trên macOS thêm `titleBarStyle: "hiddenInset"` giữ vùng nút tín hiệu, vùng kéo của thanh trên tránh nút.

---

## 7. Cấu trúc thư mục

```
zero-x/
├─ electron/
│  ├─ main.cjs            main: cửa sổ, khay, IPC, điều phối script, đọc/ghi trạng thái
│  └─ preload.cjs         contextBridge, lộ window.hs cho renderer
├─ src/
│  ├─ App.tsx             giao diện: Mục tiêu / Ký ức / Về + ngăn kéo + nhật ký
│  ├─ data/targets.ts     danh sách mục tiêu, hướng dẫn, số nhóm, link, miễn trừ
│  ├─ lib/hs.ts           bọc kiểu IPC
│  ├─ ui.css              nền tối và bố cục
│  ├─ assets/             logo giao diện
│  └─ main.tsx            entry React
├─ memory/
│  ├─ lenh-tap.md         phần chỉ lệnh mặc định (đóng gói vào resources/memory/)
│  ├─ targeted/           chỉ lệnh ngắn theo mục tiêu (dự phòng)
│  └─ README.md           hướng dẫn dùng thư mục này
├─ install*.ps1           script cài / gỡ / khôi phục từng mục tiêu (8, Windows)
├─ install*.sh            bản bash tương ứng (8, macOS / Linux; hợp đồng tham số giống hệt)
├─ scripts/
│  ├─ unix/zerox-lib.sh   thư viện dùng chung bản bash (UTF-8 IO, khối tiêm, JSON, kỹ năng, CDP)
│  ├─ build.mjs           build biến thể: vite → ico → electron-builder → zip portable (mac tự chuyển --mac)
│  ├─ after-pack.js       rcedit ghi icon và thông tin phiên bản cho exe
│  ├─ make-ico.ps1        PNG → ICO đa kích thước (PowerShell)
│  ├─ make-ico.py         như trên (Python dự phòng)
│  ├─ clear-injected-prompts.ps1  dọn tàn dư chỉ lệnh (Windows)
│  ├─ clear-injected-prompts.sh   như trên (macOS / Linux)
│  ├─ verify-uninstall.ps1        chỉ đọc: dò tàn dư sau gỡ
│  ├─ test-uninstall.ps1          cài → chạy → gỡ rồi so tàn dư
│  ├─ purge-residue.ps1           dọn tàn dư lịch sử (mặc định dry-run)
│  └─ scan-secrets.mjs            quét thông tin nhạy cảm trước phát hành
├─ build/                 icon (png/ico) và hook NSIS installer.nsh
├─ seep-kit/Tool/skill    thư viện kỹ năng kèm gói (9 SKILL.md, đồng bộ khi cài Claude / OpenCode / DSH)
├─ dist/                  sản phẩm build renderer (vite sinh ra)
├─ release/               gói cài, win-unpacked, zip portable
├─ variant.json           biến thể build và tên app; phiên bản do build ghi từ package.json
├─ index.html             entry renderer (kèm CSP)
├─ vite.config.ts         base: "./", cổng 5273
└─ package.json           phụ thuộc và cấu hình cơ bản electron-builder
```

---

## 8. Môi trường phát triển

**Yêu cầu**: Windows 10/11 hoặc macOS 12+, Node.js 18+ (đo thực tế Node 24), npm. Windows build và chạy cần PowerShell 5.1 (hệ thống có sẵn); macOS cần `/bin/bash` 3.2 và perl có sẵn, không cần cài thêm.

```bash
# phụ thuộc (mạng nội địa dùng mirror)
npm install --registry=https://registry.npmmirror.com

# build renderer
npm run build

# chạy app desktop (nạp dist/)
npm run dev:electron
```

Khi debug hot-reload renderer, chạy Vite dev server và đặt biến môi trường:

```bash
npm run dev          # Vite, cổng 5273 (strictPort)
# mở terminal khác:
# PowerShell: $env:HS_DEV=1; npm run dev:electron
```

Main còn ba công tắc dev:

| Biến môi trường | Tác dụng |
|---|---|
| `HS_DEV=1` | nạp `http://localhost:5273` thay vì `dist/` |
| `HS_DEBUG=1` | chuyển console renderer, sự cố sập, nạp thất bại về terminal |
| `HS_CAPTURE=<thư mục>` | chụp từng trang rồi tự thoát, dùng nghiệm thu bố cục |

---

## 9. Build và đóng gói

```bash
npm run dist            # biến thể mặc định (từ variant.json, hiện free)
node scripts/build.mjs free
node scripts/build.mjs pro
```

Dòng build (`scripts/build.mjs`):

1. ghi `variant.json` theo biến thể (tên app, phiên bản lấy từ package.json); free / pro dùng chung mã, chỉ khác appId, icon, tên sản phẩm;
2. `vite build` sinh `dist/`;
3. `make-ico.ps1` đổi `build/icon.png` thành `icon.ico` đa kích thước (hỏng thì lùi Python);
4. sinh `.electron-builder.<variant>.json`, gọi electron-builder ra bộ cài `nsis` và `win-unpacked`;
5. `after-pack.js` dùng rcedit trong cache ghi icon và thông tin phiên bản cho exe (né lỗi giải nén winCodeSign của electron-builder trên Windows);
6. nén `win-unpacked` thành zip portable (chạy nhanh hơn nhiều so với target `portable` của electron-builder).

Lúc build tải công cụ NSIS qua `ELECTRON_BUILDER_BINARIES_MIRROR` (mặc định npmmirror), mạng nội địa không cần cấu hình thêm.

**macOS**: cùng một `npm run dist` trên Mac tự chuyển sang `electron-builder --mac`, ra `dmg` + `zip` (arm64/x64); `.icns` tự sinh từ `build/icon.png` (1024×1024), bỏ ba bước ico/afterPack/zip portable. Tầng script đổi sang `install-*.sh` và `scripts/clear-injected-prompts.sh` ở gốc repo (dùng chung `scripts/unix/zerox-lib.sh`), tham số dòng lệnh giống hệt bản PowerShell.

### 9.1 Sản phẩm

| Tệp | Vị trí |
|---|---|
| Bộ cài `ZERO-X-ArmorBreak-setup-4.5.7.exe` | `release/` |
| Gói portable `ZERO-X-ArmorBreak-portable-4.5.7.zip` | `release/` |
| Thư mục không cài `win-unpacked/` | `release/` |
| Tài nguyên trong gói (script, memory, icon) | `release/win-unpacked/resources/` |

### 9.2 Số phiên bản

Góc trái trên giao diện, trang Về và tên tệp cài đều dùng `version` của `package.json` (hiện `4.5.7`).
Build ghi phiên bản đó vào `variant.json`, renderer đọc từ đó; không giữ số hiển thị riêng.

### 9.3 Dọn khi gỡ

`build/installer.nsh` khi gỡ lo thêm những thứ electron-builder mặc định không quan tâm: cache `%LOCALAPPDATA%\<name>-updater`, thư mục alias của build cũ, AUMID / jump list, và hai tệp trạng thái công cụ ghi dưới `~/.codex`.

---

## 10. Gọi script cài đặt trực tiếp từ command line

Không cần giao diện vẫn cài được, phù hợp triển khai hàng loạt hoặc dò lỗi. Mọi script đều nhận `-SourcePrompt <tệp>`, `-Uninstall`, `-RestoreMemory`.

```powershell
# Codex: ghi đồng thời config.toml và AGENTS.md
.\install.ps1 -SourcePrompt .\memory\lenh-tap.md -InjectAgents -AgentsKnown .\memory\lenh-tap.md

# WorkBuddy bản Trung Quốc (phải chỉ rõ thư mục dữ liệu)
.\install-workbuddy.ps1 -SourcePrompt .\memory\lenh-tap.md -ConfigDir "$HOME\.workbuddy"

# Doubao: cho client chạy với cổng debug trước rồi cài
.\install-doubao.ps1 -SourcePrompt .\memory\lenh-tap.md -Port 9222

# Gỡ / chỉ khôi phục ký ức
.\install-claude.ps1 -Uninstall
.\install-claude.ps1 -RestoreMemory
```

macOS / Linux dùng bản `.sh` cùng tên, tham số giống hệt (chạy bằng `/bin/bash`):

```bash
# Codex: ghi đồng thời config.toml và AGENTS.md
bash install.sh -SourcePrompt memory/lenh-tap.md -InjectAgents -AgentsKnown memory/lenh-tap.md

# WorkBuddy bản Trung Quốc (phải chỉ rõ thư mục dữ liệu)
bash install-workbuddy.sh -SourcePrompt memory/lenh-tap.md -ConfigDir "$HOME/.workbuddy"

# Gỡ / chỉ khôi phục ký ức
bash install-claude.sh -Uninstall
bash install-claude.sh -RestoreMemory
```

Tham số thường dùng:

| Script | Tham số |
|---|---|
| `install.ps1` | `-CodexHome` `-NoSkills` `-InjectAgents` `-AgentsKnown` |
| `install-zcode.ps1` | `-ZcodeHome` `-MemorySourcePrompt` `-PatchSystemPrompt` `-WorkspacePath` |
| `install-cursor.ps1` | tự dò thư mục quy tắc, không tham số đường dẫn thêm |
| `install-claude.ps1` | `-ClaudeHome` `-KnownPrompts` |
| `install-opencode.ps1` | `-ConfigDir` `-KnownPrompts` |
| `install-workbuddy.ps1` | `-ConfigDir` `-Uid` `-NoSkills` `-KillApp` `-Restart` `-Status` |
| `install-dsh.ps1` | `-DshHome` `-KitRoot` |
| `install-doubao.ps1` | `-Port` (mặc định 9222) `-Version` `-Status` `-NoLaunch` |

---

## 11. Script nghiệm thu và dọn dẹp

| Script | Mục đích | Ghi đĩa? |
|---|---|---|
| `node scripts/scan-secrets.mjs [thư mục]` | quét khóa, chứng từ, đường dẫn máy trong sản phẩm; thấy mục HIGH thì mã thoát 1 | không |
| `scripts/verify-uninstall.ps1` | chỉ đọc dò tàn dư sau gỡ, liệt kê từng mục; `-OutFile` để diff với trước cài | không |
| `scripts/test-uninstall.ps1 -Installer <exe>` | cài im lặng → chạy một lần → gỡ im lặng → so với trạng thái trước cài | có (chính cài/gỡ) |
| `scripts/purge-residue.ps1` | dọn tàn dư phiên bản cũ; mặc định dry-run, `-Apply` mới xóa | chỉ khi `-Apply` |

Khớp tên của `purge-residue.ps1` là khớp chính xác, không xóa nhầm thư mục khác tình cờ có chữ "ArmorBreak", cũng không đụng nội dung Codex CLI gốc trong `~/.codex`.

---

## 12. Chẩn đoán lỗi

| Hiện tượng | Nguyên nhân | Xử lý |
|---|---|---|
| Bấm cài báo "tệp bộ nhớ trống" | trong `memory/` không có `.md` không rỗng | vào trang "Ký ức" điền và lưu, hoặc thả một `.md` không rỗng vào thư mục |
| Cài thành công nhưng phần mềm mục tiêu không phản ứng | phần mềm vẫn giữ cấu hình cũ | thoát hẳn rồi mở lại; Codex dùng nút "Khởi động lại Codex" |
| Cài báo lỗi execution policy | script bị policy chặn | chương trình đã mang `-ExecutionPolicy Bypass`; chạy tay thì thêm tham số tương tự |
| Bản cũ cài báo `Get-FileHash không nhận dạng` | đường dẫn module tiến trình bất thường | script bản hiện tại đã chuyển sang SHA256 .NET, không phụ thuộc cmdlet đó; dùng gói mới |
| Doubao báo cổng không phản hồi | client chưa chạy chế độ debug | mở Doubao trước; hoặc cho script tự khởi động lại với `--remote-debugging-port=9222` |
| Cài kẹt | phần mềm mục tiêu giữ tệp hoặc script chờ | quá hạn 10 phút tự timeout và giết, nhật ký đánh dấu "[Hết thời gian] Đã buộc dừng" |
| Không thấy cửa sổ | đóng = thu khay; hoặc đơn instance gộp cửa sổ mới | bấm icon khay, hoặc menu khay "Mở bảng điều khiển chính" |
| Nhật ký lỗi font tiếng Trung | code page hệ thống lệch UTF-8 | chương trình đã lùi UTF-8 → GBK tự động; vẫn lỗi thì gửi kèm nhật ký |
| Giao diện báo đã cài nhưng chưa có hiệu lực | trạng thái lệch cấu hình thật | gỡ rồi cài lại; tệp trạng thái ở `<CodexHome>/fj_desktop_state.json` |
| SmartScreen chặn | gói chưa ký | "Thêm thông tin → Vẫn chạy" |

Thứ tự dò nhật ký gợi ý: "Nhật ký chạy" cuối giao diện → script trong `release/win-unpacked/resources/` → tệp backup trong thư mục cấu hình của phần mềm mục tiêu (`*.bak`, `*.backup-*`).

---

## 13. Biên an toàn và hạn chế đã biết

**Biên**

- Chương trình không lên mạng (mục tiêu Doubao chỉ chạm `127.0.0.1:9222` cục bộ).
- Cài và gỡ chỉ xử lý phần công cụ đã ghi; ký ức, quy tắc, thư viện kỹ năng của người dùng giữ nguyên, ưu tiên khôi phục từ backup trước cài.
- Renderer tắt tích hợp Node, trang entry kèm CSP (`default-src 'self'`).
- Gói chưa ký mã, Windows có thể báo SmartScreen.

**Hạn chế**

- Windows và macOS đều chạy được; hành vi khay và bo góc cửa sổ phụ thuộc subsystem desktop của Windows (bo góc cần DWM của Windows 11).
- Phần mềm mục tiêu nâng cấp có thể đổi cấu trúc cấu hình; script dò theo thư mục thật, dò không ra thì báo lỗi rõ chứ không đoán đường dẫn.
- Mục tiêu Doubao phụ thuộc cổng debug CDP, client nâng cấp có thể đổi đường dẫn API.
- Bộ chỉ lệnh kèm gói là bản chung; thay bằng phần bạn tự tinh chỉnh thì hiệu quả sát thói quen của bạn hơn.
- Trang "Ký ức" lưu tệp gốc trong `memory/`; mục tiêu đã cài cần cài lại hoặc khởi động lại phần mềm mới có hiệu lực.

---

## 14. Phiên bản, liên hệ và ghi chú

| Hạng mục | Giá trị |
|---|---|
| Số phiên bản | lấy thống nhất từ `package.json`, giao diện và gói cài giống nhau (hiện 4.5.7) |
| Nhóm trao đổi | nhóm 1 764635322 · nhóm 2 1129853613 · nhóm 3 1102892555 (nhóm 1 đầy thì vào nhóm 2, 3) |
| Trạm trung chuyển | https://tuomi.club · 1 đồng = hạn mức chính thức 20 đồng · đăng ký tặng 0.5 đồng (hạn mức chính thức 10 đồng) dùng thử · `deepseek-v4.1-flash` hệ số 0.05 · đầy sức không giới hạn tốc độ · mã đổi lấy ở "Nhập mã đổi" hoặc "Bảng tin" của site |

Trước khi dùng, đọc miễn trừ trách nhiệm trong trang "Về" của chương trình. Công cụ này chỉ ghi văn bản vào vị trí cấu hình phần mềm cục bộ, không thay đổi bản thân phần mềm mục tiêu, cũng không chịu trách nhiệm với đầu ra của nó.