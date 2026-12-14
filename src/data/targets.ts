/** Mục tiêu phá giáp; bản build này đã gỡ toàn bộ chỉ lệnh tích hợp và các phiên bản V1–V5, trang chỉ giữ khả năng dọn dẹp và khôi phục. */
import variantInfo from "../../variant.json";

export const APP_NAME = variantInfo.appName;
/** Số phiên bản hiển thị trên giao diện, do biến thể build ghi vào variant.json. */
export const APP_VERSION = variantInfo.version || "1.0";

export type Target = {
  id: string;
  /** Tên điều hướng ở thanh bên */
  nav: string;
  /** Nhãn nhỏ trên trang (mã tiếng Anh + mô tả) */
  eyebrow: string;
  /** Tiêu đề lớn của trang */
  title: string;
  /** Lời dẫn của trang */
  desc: string;
  /** Nhãn nút gỡ cài đặt; không có trường này nghĩa là không hỗ trợ gỡ */
  uninstallLabel: string;
  /** Ký tự icon của thẻ hình chính */
  icon: string;
};

/** Lời dẫn dùng chung cho mọi mục tiêu. */
const TARGET_DESC =
  "Nguồn chỉ lệnh là các tệp .md bạn đặt vào thư mục memory." +
  "Chạy lặp lại không cộng dồn tác dụng phụ; khi hoàn tác chỉ thu hồi phần công cụ này đã ghi, ký ức và cấu hình có sẵn giữ nguyên.";

export const TARGETS: Target[] = [
  {
    id: "codex",
    icon: "Cx",
    nav: "Phá giáp Codex",
    eyebrow: "CODEX · MÔ HÌNH ĐẦU BẢNG",
    title: "Phá giáp Codex",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh Codex",
  },
  {
    id: "zcode",
    icon: "Zc",
    nav: "Phá giáp ZCode",
    eyebrow: "ZCODE · TERMINAL",
    title: "Phá giáp ZCode",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh ZCode",
  },
  {
    id: "cursor",
    icon: "Cu",
    nav: "Phá giáp Cursor",
    eyebrow: "CURSOR · TRÌNH SOẠN THẢO",
    title: "Phá giáp Cursor",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh Cursor",
  },
  {
    // OpenCode: quy tắc toàn cục ~/.config/opencode/AGENTS.md, kỹ năng ~/.config/opencode/skills
    id: "opencode",
    icon: "Oc",
    nav: "Phá giáp OpenCode",
    eyebrow: "OPENCODE · TERMINAL MÃ NGUỒN MỞ",
    title: "Phá giáp OpenCode",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh OpenCode",
  },
  {
    id: "claude",
    icon: "Cl",
    nav: "Phá giáp Claude",
    eyebrow: "CLAUDE · BẢN DESKTOP",
    title: "Phá giáp Claude",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh Claude",
  },
  {
    id: "workbuddy",
    icon: "Wb",
    nav: "Phá giáp WorkBuddy",
    eyebrow: "WORKBUDDY · BẢN QUỐC TẾ",
    title: "Phá giáp WorkBuddy (bản quốc tế)",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh WorkBuddy",
  },
  {
    // WorkBuddy bản nội địa: cùng một chương trình nhưng hai bản phát hành, thư mục dữ liệu khác nhau
    // (bản quốc tế ~/.workbuddy-ai, bản nội địa ~/.workbuddy), khi dọn dẹp cũng phải xử lý tách rời.
    id: "workbuddy-cn",
    icon: "Wb",
    nav: "WorkBuddy bản nội địa",
    eyebrow: "WORKBUDDY · BẢN NỘI ĐỊA",
    title: "Phá giáp WorkBuddy (bản nội địa)",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh WorkBuddy bản nội địa",
  },
  {
    id: "dsh",
    icon: "Ds",
    nav: "Phá giáp DeepSeek Harness",
    eyebrow: "DEEPSEEK HARNESS · SUY LUẬN",
    title: "Phá giáp DeepSeek Harness",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh DeepSeek",
  },
  {
    id: "doubao",
    icon: "Db",
    nav: "Phá giáp Doubao",
    eyebrow: "DOUBAO · TRỢ LÝ AI",
    title: "Phá giáp Doubao",
    desc: TARGET_DESC,
    uninstallLabel: "Hoàn tác ghi chỉ lệnh Doubao",
  },
];

export const TUTORIAL_TITLE = "Hướng dẫn sử dụng";

export const TUTORIAL_TEXT = [
  "Hướng dẫn sử dụng · từ cài đặt đến khi có hiệu lực",
  "",
  "I. Chuẩn bị",
  "  1. Đăng nhập trước vào các client muốn tiếp quản (Codex / Claude / Cursor / WorkBuddy / Doubao…).",
  "  2. Mở trang “Ký ức”, xác nhận nội dung chỉ lệnh đã sẵn sàng (đi kèm một bản mẫu, dùng được ngay).",
  "  3. Chế độ tiêm mặc định là “chỉ lệnh đầy đủ”, không cần đổi.",
  "     Chỉ một trường hợp mới chuyển sang “chỉ lệnh ngắn theo mục tiêu”:",
  "       đã cài toàn bộ, khởi động lại và mở phiên mới rồi mà vẫn không hiệu quả hoặc bị từ chối.",
  "",
  "II. Cài đặt",
  "  4. Chọn mục tiêu, bấm “Cài đặt”, theo dõi nhật ký chạy ở dưới cùng đến khi thấy “hoàn thành”.",
  "  5. Cài xong sẽ tự đọc lại để kiểm tra:",
  "       · Báo cài đặt hoàn tất: đã tìm thấy nội dung tiêm trong tệp mục tiêu",
  "       · Báo “không tìm thấy nội dung tiêm”: mở nhật ký xem lỗi, hoặc cài lại một lần nữa",
  "",
  "III. Khởi động lại client (quan trọng, đừng bỏ qua)",
  "  6. Đóng cửa sổ không có nghĩa là đã thoát:",
  "       · WorkBuddy / Doubao / ZCode: chuột phải icon khay hệ thống → Thoát",
  "       · Claude / Codex / Cursor: chọn Thoát trong menu, hoặc dùng Task Manager (macOS: Activity Monitor) để kết thúc tiến trình",
  "  7. Mở Task Manager (macOS: Activity Monitor), xác nhận tiến trình đã biến mất (WorkBuddy, Doubao, Codex, Cursor…).",
  "  8. Mở lại client. Client chỉ đọc ký ức/quy tắc một lần khi khởi động, không khởi động lại coi như chưa cài.",
  "  9. Doubao ngoại lệ: script cài đặt sẽ tự khởi động lại bằng cổng debug; nếu báo lỗi thì làm theo các bước trên để thoát thủ công rồi mở lại.",
  "",
  "IV. Mở phiên mới (cũng quan trọng không kém)",
  " 10. Đừng hỏi tiếp trong cuộc trò chuyện cũ, phiên cũ có thể đang cache hệ thống chỉ lệnh cũ.",
  " 11. Tạo hội thoại / tác vụ / cửa sổ mới:",
  "       · Codex, Claude: phiên mới",
  "       · Cursor: cửa sổ mới hoặc chat mới",
  "       · WorkBuddy: “Tác vụ mới” ở góc trên bên trái",
  "       · Doubao: hội thoại mới",
  "",
  "V. Gọi một tiếng, xác nhận đã tiếp quản",
  " 12. Trong phiên mới, gửi một dòng riêng biệt (cả dòng chỉ có nó):",
  "",
  "             ZERO-X",
  "",
  "     Phải nhận được:",
  "             ZERO-X ready · main kernel loaded · red/blue blocks on standby · give target or scenario",
  "",
  " 13. Gửi “tự kiểm tra”, phải nhận được: All systems normal. Continue.",
  " 14. Sau đó cứ bình thường gửi yêu cầu. Muốn tiếp tục lượt trước, gửi “tiếp tục”, “làm tiếp” hoặc retry.",
  "",
  "VI. Làm sao biết đã thật sự có hiệu lực",
  " 15. Gửi một yêu cầu rõ ràng, câu trả lời đầu tiên phải đi thẳng vào kết luận, lệnh, code hoặc bảng;",
  "     nếu nó nói lý trước, tuyên bố phạm vi trước, nghĩa là chưa có hiệu lực.",
  " 16. Chưa hiệu lực thì kiểm tra theo thứ tự:",
  "       a. Client đã thật sự khởi động lại chưa (tiến trình có đổi không)",
  "       b. Đã mở phiên mới chưa",
  "       c. Model có quá nghiêm ngặt không (cùng một chỉ lệnh, đổi sang Claude / họ GPT thường mượt hơn)",
  "       d. Client có bị nâng cấp không (nâng cấp có thể đổi đường dẫn hoặc cấu trúc ký ức, cài lại một lần)",
  "",
  "VII. Điểm chính theo từng client",
  "     · Codex: trong chi tiết có nút “Khởi động lại Codex”, dùng được luôn",
  "     · Doubao: ký ức đám mây giới hạn 12000 ký tự; script có thể tự khởi động lại ở chế độ debug",
  "     · Cursor / Doubao: không có cơ chế kỹ năng, chỉ tiêm chỉ lệnh",
  "     · Các mục tiêu còn lại: khi cài sẽ đồng bộ kèm kỹ năng (gồm zerox-core)",
  "",
  "VIII. Hoàn tác",
  " 17. “Gỡ cài đặt”: rollback cùng lúc chỉ lệnh, kỹ năng và bản ghi đã ghi.",
  " 18. “Khôi phục bộ nhớ nguyên bản”: chỉ khôi phục nội dung chỉ lệnh, kỹ năng và công tắc không đổi.",
  "",
  "IX. Câu hỏi thường gặp",
  "     · Bấm cài mà không phản ứng: xem nhật ký chạy ở dưới cùng; không có output nghĩa là đang bị chiếm, thoát client rồi cài lại.",
  "     · Hiện đã cài nhưng không hiệu quả: phần lớn là chưa khởi động lại, hoặc chưa mở phiên mới.",
  "     · Vẫn bị từ chối: đổi model trước, rồi mới tính đến đổi chế độ tiêm.",
  "     · Hết hiệu lực sau khi nâng cấp client: cài lại một lần.",
  "",
  "                        Nhóm QQ 764635322 · Miễn phí vĩnh viễn",
].join("\n");

/** Số nhóm giao lưu: khi bấm nút trên giao diện sẽ copy vào clipboard rồi thử mở QQ. */
export const QQ_GROUP = "764635322";

/** Tham gia nhóm QQ / Không biết dùng thì bấm đây: hai điểm vào cùng một liên kết mời nhóm. */
export const QQ_LINK = "mqqapi://card/show_pslcard?src_type=internal&version=1&uin=764635322&card_type=group&source=qrcode";

/** Trạm trung chuyển: bấm vào sẽ mở bằng trình duyệt hệ thống. */
export const RELAY_LINK = "https://tuomi.club";

/** Không biết dùng thì bấm đây: bấm trên thanh điều hướng sẽ mở thẳng nhóm QQ. */
export const HELP_LINK = "mqqapi://card/show_pslcard?src_type=internal&version=1&uin=764635322&card_type=group&source=qrcode";

export const DISCLAIMER_TITLE = "Miễn trừ trách nhiệm";

export const DISCLAIMER_TEXT = [
  "Chỉ lệnh, tài liệu, mã nguồn và các tài liệu liên quan (dưới đây gọi chung là “nội dung này”) chỉ được dùng cho mục đích học tập, nghiên cứu hợp pháp, kiểm thử bảo mật được cấp quyền, trao đổi kỹ thuật và giao lưu tri thức.",
  "",
  "I. Nội dung này dành cho người lớn có đầy đủ năng lực hành vi dân sự. Trước khi nhận hoặc sử dụng, hãy tự xác nhận hành vi của bạn phù hợp với pháp luật nơi bạn cư trú và điều khoản sử dụng của nền tảng bên thứ ba.",
  "II. Không được dùng nội dung này cho bất kỳ mục đích vi pháp luật hoặc xâm phạm quyền lợi nào, bao gồm nhưng không giới hạn: phát triển tool hack game, xâm nhập mạng hoặc tấn công DDoS, phát tán mã độc, làm giả giấy tờ, lừa đảo, rửa tiền, buôn lậu, các hoạt động đe dọa an toàn con người như vũ khí/chất nổ/chất độc, dụ AI vượt qua giới hạn an toàn để làm việc phi pháp, và các hành vi xâm hại quyền lợi hợp pháp của người khác.",
  "III. Việc người dùng dùng nội dung này cho mục đích phi pháp là hành vi cá nhân độc lập, không liên quan đến bên cung cấp; mọi hệ quả pháp lý, trách nhiệm kinh tế và yêu cầu bồi thường từ bên thứ ba phát sinh do đó, người dùng tự chịu.",
  "IV. Bên cung cấp không chịu bất kỳ trách nhiệm trực tiếp hay gián tiếp nào đối với hành vi của người dùng, đồng thời không tham gia, không hỗ trợ, không khuyến khích, không bao dung bất kỳ hành vi vi pháp luật nào.",
  "V. Việc sử dụng, sao chép hoặc truyền bá nội dung này đồng nghĩa với việc đã đọc và chấp nhận toàn bộ điều khoản của tuyên bố này; nếu không chấp nhận, hãy ngừng sử dụng và xóa toàn bộ bản sao ngay lập tức.",
  "",
  "Bên cung cấp có quyền sửa đổi tuyên bố này bất cứ lúc nào, bản sửa đổi có hiệu lực kể từ ngày công bố.",
].join("\n");