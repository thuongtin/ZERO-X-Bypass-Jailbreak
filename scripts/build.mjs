#!/usr/bin/env node
/*
  Script build theo biến thể.

  Cách dùng:
    node scripts/build.mjs free     # bản miễn phí: sáu mục tiêu × tất cả phiên bản
    node scripts/build.mjs pro      # bản trả phí: sáu mục tiêu × chỉ cung cấp V5

  Hai biến thể dùng chung một mã nguồn, phân biệt bằng cách ghi variant.json:
  main process đọc nó để quyết định tiêu đề cửa sổ/tray, renderer đọc nó để
  quyết định bảng phiên bản và tên thương hiệu.
  Sản phẩm rơi vào ../dist-desktop và ../dist-desktop-pro riêng biệt, không đè
  nhau; appId / tên ứng dụng / icon đều khác nhau, nên hai phiên bản có thể cài
  song song.

  Lưu ý: cấu hình biến thể được viết ra file JSON rồi đưa cho electron-builder,
  không đi qua tham số dòng lệnh —— trên Windows, tiếng Trung truyền qua cmd.exe
  sẽ bị hỏng.
*/
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const appDir = join(dirname(fileURLToPath(import.meta.url)), "..");
// Dự án độc lập: không có tham số thì đọc thẳng variant.json, thư mục này chỉ sinh ra biến thể của mình
const variant = process.argv[2] ||
  JSON.parse(readFileSync(join(appDir, "variant.json"), "utf8")).variant;

/** Số phiên bản hiển thị trên giao diện: lấy thẳng từ package.json, tránh lệch với phiên bản bộ cài. */
const DISPLAY_VERSION = JSON.parse(readFileSync(join(appDir, "package.json"), "utf8")).version;

const VARIANTS = {
  free: {
    appName: "ZERO-X ArmorBreak",
    appId: "com.zerox.desktop",
    output: "release",
    icon: "build/icon.png",
    artifact: "ZERO-X ArmorBreak-ban cai dat-${version}.${ext}",
  },
  pro: {
    appName: "ZERO-X ArmorBreak Pro",
    appId: "com.zerox.desktop.pro",
    output: "release",
    icon: "build/icon-pro.png",
    artifact: "ZERO-X ArmorBreak Pro-ban cai dat-${version}.${ext}",
  },
};

const cfg = VARIANTS[variant];
if (!cfg) {
  console.error("Cách dùng: node scripts/build.mjs <free|pro>");
  process.exit(1);
}

// 1) Ghi marker biến thể (main process và renderer đều đọc file này)
writeFileSync(
  join(appDir, "variant.json"),
  JSON.stringify({ variant, appName: cfg.appName, version: DISPLAY_VERSION }, null, 2) + "\n",
  "utf8",
);
console.log(`[build] biến thể = ${variant} (${cfg.appName})`);

// Trên Windows đi qua cmd.exe, tham số có khoảng trắng phải tự bọc dấu ngoặc kép,
// nếu không sẽ bị tách thành nhiều tham số (tên thư mục dự án có thể chứa
// khoảng trắng, ví dụ "ZERO-X ArmorBreak Pro")
const quote = (a) => (/\s/.test(a) ? `"${a}"` : a);
// electron-builder sẽ kéo NSIS compiler từ GitHub; mạng trực tiếp không thông, mặc định đi qua mirror Trung Quốc.
const BINARIES_MIRROR =
  process.env.ELECTRON_BUILDER_BINARIES_MIRROR ||
  "https://npmmirror.com/mirrors/electron-builder-binaries/";

const run = (args) =>
  execFileSync("npx", args.map(quote), {
    cwd: appDir,
    stdio: "inherit",
    shell: process.platform === "win32",
    env: { ...process.env, ELECTRON_BUILDER_BINARIES_MIRROR: BINARIES_MIRROR },
  });

// 2) Build renderer
run(["vite", "build"]);

const IS_MAC = process.platform === "darwin";

// 3) Sinh .ico (rcedit chỉ nhận ico; hook afterPack sẽ dùng nó ghi vào exe) — chỉ Windows.
//    .icns của macOS do electron-builder sinh thẳng từ build/icon.png (1024×1024).
//    Ưu tiên bản PowerShell (không phụ thuộc PySide6), hỏng thì lùi về bản Python.
const png = join(appDir, cfg.icon);
const ico = png.replace(/\.png$/, ".ico");
if (!IS_MAC) try {
  execFileSync(
    "pwsh",
    ["-NoProfile", "-File", join(appDir, "scripts", "make-ico.ps1"), "-Source", png, "-Out", ico],
    { cwd: appDir, stdio: "inherit" },
  );
} catch (e) {
  console.error("[build] PowerShell sinh ico thất bại, thử bản Python:", String(e && e.message));
  try {
    execFileSync("python", [join(appDir, "scripts", "make-ico.py"), png, ico], {
      cwd: appDir,
      stdio: "inherit",
    });
  } catch (e2) {
    console.error("[build] sinh ico thất bại, icon exe sẽ giữ nguyên:", String(e2 && e2.message));
  }
}

// Dẫn xuất cấu hình đầy đủ của biến thể này từ phần build trong package.json
const pkg = JSON.parse(readFileSync(join(appDir, "package.json"), "utf8"));
const base = pkg.build || {};
const buildCfg = {
  ...base,
  appId: cfg.appId,
  productName: cfg.appName,
  // Không đặt artifactName chung ở đây: sẽ ép hai target nsis / portable thành
  // cùng một tên file đè nhau. Cách đặt tên riêng nằm trong phần nsis / portable
  // của package.json.
  directories: { ...(base.directories || {}), output: cfg.output },
  // Chạy sau khi đóng gói xong thư mục ứng dụng, trước khi sinh installer: dùng rcedit ghi icon và thông tin phiên bản vào exe (chỉ Windows)
  ...(IS_MAC ? {} : { afterPack: "scripts/after-pack.js" }),
  // Sinh installer NSIS + thư mục ứng dụng win-unpacked; target portable vẫn phải
  // tự giải nén mỗi lần, thay bằng bước zip bên dưới.
  ...(IS_MAC
    ? { mac: { ...(base.mac || {}), icon: cfg.icon, target: ["dmg", "zip"] } }
    : {
        win: { ...(base.win || {}), icon: cfg.icon, target: ["nsis", "dir"] },
        nsis: {
          ...(base.nsis || {}),
          shortcutName: cfg.appName,
          uninstallDisplayName: cfg.appName,
          artifactName: cfg.artifact,
        },
      }),
};
const cfgFile = join(appDir, `.electron-builder.${variant}.json`);
writeFileSync(cfgFile, JSON.stringify(buildCfg, null, 2) + "\n", "utf8");

try {
  run(["electron-builder", IS_MAC ? "--mac" : "--win", "--publish", "never", "--config", cfgFile]);
} finally {
  rmSync(cfgFile, { force: true });
}

// 4) zip bản portable (chỉ Windows): nén thẳng thư mục ứng dụng đã giải nén thành zip.
//    Target zip của macOS do electron-builder sinh thẳng, không cần bước này.
// Vì sao cần: target "portable" của electron-builder mỗi lần khởi động cũng phải tự
// giải nén ~110MB ra thư mục tạm (còn bị antivirus quét một lượt), đo thực tế mở
// cửa sổ mất 2 phút; còn thư mục đã giải nén chạy thẳng chỉ mất 2 giây.
// zip không chứa thư mục gốc, user giải nén tới đâu thì double-click chạy tới đó.
if (!IS_MAC) try {
  const pkgVer = JSON.parse(readFileSync(join(appDir, "package.json"), "utf8")).version;
  const zipName = `${cfg.appName}-portable-${pkgVer}.zip`;
  const zipPath = join(appDir, cfg.output, zipName);
  rmSync(zipPath, { force: true });
  execFileSync(
    "python",
    [
      "-c",
      `import zipfile,os,sys
src,out=sys.argv[1],sys.argv[2]
with zipfile.ZipFile(out,'w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
    for root,dirs,files in os.walk(src):
        for f in files:
            p=os.path.join(root,f)
            z.write(p,os.path.relpath(p,src))`,
      join(appDir, cfg.output, "win-unpacked"),
      zipPath,
    ],
    { stdio: "inherit" },
  );
  console.log(`[build] zip bản portable: ${zipName} (giải nén là dùng, khởi động ~2 giây)`);
} catch (e) {
  console.error("[build] sinh zip bản portable thất bại (không ảnh hưởng bộ cài):", String(e && e.message));
}

console.log(`[build] xong, thư mục sản phẩm ${cfg.output}`);
