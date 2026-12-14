"use strict";
/*
  Hook afterPack của electron-builder.

  Thời điểm vừa đúng: thư mục ứng dụng đã đóng gói xong nhưng installer chưa
  sinh ra, nên exe sửa ở đây sẽ được đóng gói cùng vào bộ cài, cài ra sẽ có
  icon và thông tin phiên bản đúng.

  Vì sao không dùng signAndEditExecutable của electron-builder:
  Trên Windows nó phải giải nén gói winCodeSign trước, trong gói có symlink của
  macOS, quyền thường không tạo được, giải nén lỗi là cả build dừng; hơn nữa nó
  tính cache key mới mỗi lần, prefill cache cũng vô ích. rcedit vốn nằm sẵn trong
  gói đó, ta gọi thẳng nó.
*/

const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

/** Tìm rcedit-x64.exe trong cache của electron-builder (bản nào giải nén thành công để lại cũng được). */
function findRcedit() {
  const cacheRoot = path.join(
    process.env.LOCALAPPDATA || path.join(process.env.USERPROFILE || "", "AppData", "Local"),
    "electron-builder",
    "Cache",
    "winCodeSign",
  );
  let dirs = [];
  try {
    dirs = fs.readdirSync(cacheRoot);
  } catch {
    return null;
  }
  for (const d of dirs) {
    const p = path.join(cacheRoot, d, "rcedit-x64.exe");
    if (fs.existsSync(p)) return p;
  }
  return null;
}

exports.default = async function afterPack(context) {
  const appDir = context.appOutDir;
  const productName =
    (context.packager && context.packager.appInfo && context.packager.appInfo.productName) ||
    "app";
  const exePath = path.join(appDir, productName + ".exe");
  if (!fs.existsSync(exePath)) {
    console.log("[after-pack] không tìm thấy exe, bỏ qua:", exePath);
    return;
  }

  const rcedit = findRcedit();
  if (!rcedit) {
    console.log("[after-pack] không thấy rcedit-x64.exe, bỏ qua ghi icon");
    return;
  }

  // Chọn icon theo biến thể (build.mjs sẽ chuyển PNG sang .ico trước)
  const appRoot = path.join(__dirname, "..");
  let variant = "free";
  try {
    variant = JSON.parse(fs.readFileSync(path.join(appRoot, "variant.json"), "utf8")).variant;
  } catch {
    /* dùng mặc định */
  }
  const ico = path.join(appRoot, "build", variant === "pro" ? "icon-pro.ico" : "icon.ico");

  const args = [
    exePath,
    "--set-version-string", "ProductName", productName,
    "--set-version-string", "FileDescription", productName,
    "--set-version-string", "CompanyName", "ZERO-X",
    "--set-file-version", "1.0.0",
    "--set-product-version", "1.0.0",
  ];
  if (fs.existsSync(ico)) {
    args.push("--set-icon", ico);
  } else {
    console.log("[after-pack] file icon không tồn tại, chỉ ghi thông tin phiên bản:", ico);
  }

  try {
    execFileSync(rcedit, args, { stdio: "inherit" });
    console.log("[after-pack] đã ghi icon và thông tin phiên bản:", path.basename(exePath));
  } catch (e) {
    console.log("[after-pack] rcedit thất bại:", String(e && e.message));
  }

  // Gỡ cài đặt một chạm cho bản portable: copy script vào thư mục gốc ứng dụng,
  // sau khi giải nén nằm cạnh exe, double-click là gỡ sạch.
  // Bản portable không có installer, xóa thư mục chính là gỡ —— nhưng xóa thẳng
  // tay sẽ để lại %APPDATA%\<name>, file trạng thái dưới ~/.codex và shortcut;
  // hai file này chịu trách nhiệm dọn nốt chúng.
  for (const f of ["portable-uninstall.ps1", "uninstall-portable.bat"]) {
    const src = path.join(appRoot, f);
    if (!fs.existsSync(src)) {
      console.log("[after-pack] thiếu script gỡ bản portable, bỏ qua:", f);
      continue;
    }
    try {
      fs.copyFileSync(src, path.join(appDir, f));
      console.log("[after-pack] đã đặt script gỡ bản portable:", f);
    } catch (e) {
      console.log("[after-pack] copy thất bại:", f, String(e && e.message));
    }
  }
};
