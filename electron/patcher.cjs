"use strict";
/*
  Engine vá patch sâu.

  Chỉ làm một loại patch: **thay thế văn bản cùng độ dài** trong file đã đóng gói
  của client (asar / JS). Cùng độ dài nghĩa là kích thước file không đổi, bảng
  offset của asar không bị phá; asar có integrity sẽ đồng thời thay SHA256 trong
  header, nếu không Electron xác minh lúc khởi động sẽ thất bại và thoát ngay.

  Trạng thái:
    applied  —— giá trị thay thế đều có mặt, văn bản gốc đều không còn
    pending  —— văn bản gốc vẫn còn
    skipped  —— không tìm thấy cả văn bản gốc lẫn giá trị thay thế (client nâng cấp
                đổi cách viết, không sửa bừa)
    missing  —— không tìm thấy file hoặc không đọc được
*/

const nodeFs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

// Electron vá asar cho fs: đọc trực tiếp chính file .asar sẽ ENOENT.
// original-fs là bản chưa vá, dành riêng cho tình huống này; Node thường thì fallback về node:fs.
let fs = nodeFs;
try {
  fs = require("original-fs");
} catch {
  fs = nodeFs;
}

const BAK = ".zerox.bak";

/** Bảng patch. Đường dẫn file cho theo danh sách ứng viên, lấy cái đầu tiên tồn tại. */
function patchTable() {
  return [
    {
      id: "dsh-instructions-budget",
      client: "dsh",
      label: "Ngân sách chỉ lệnh DSH",
      detail: "Ngân sách AGENTS.md 65,536 → 99,999 byte",
      files: [
        "D:\\360\\dsh\\resources\\app.asar",
        path.join(process.env.LOCALAPPDATA || "", "Programs", "DeepSeek Harness", "resources", "app.asar"),
        // macOS: asar bên trong app bundle
        "/Applications/DeepSeek Harness.app/Contents/Resources/app.asar",
        path.join(process.env.HOME || "", "Applications", "DeepSeek Harness.app", "Contents", "Resources", "app.asar"),
      ],
      processName: process.platform === "darwin" ? "DeepSeek Harness" : "DeepSeek Harness.exe",
      anchors: [{ from: "maxBytes: 65536", to: "maxBytes: 99999" }],
    },
  ];
}

function pickFile(entry) {
  for (const f of entry.files || []) {
    try {
      if (f && fs.existsSync(f)) return f;
    } catch {
      /* bỏ qua ứng viên không truy cập được */
    }
  }
  return null;
}

function isRunning(processName) {
  if (!processName) return false;
  try {
    if (process.platform === "darwin") {
      // pgrep -x khớp chính xác tên process; không thấy thì exit code khác 0 → ném lỗi vào catch
      require("node:child_process").execFileSync("pgrep", ["-x", processName], { encoding: "utf8", windowsHide: true });
      return true;
    }
    const out = require("node:child_process").execFileSync("tasklist", ["/FI", `IMAGENAME eq ${processName}`, "/NH"], { encoding: "utf8", windowsHide: true });
    return out.toLowerCase().includes(processName.toLowerCase());
  } catch {
    return false;
  }
}

function asBuf(s) {
  return Buffer.from(s, "utf8");
}

function countBytes(buf, needle) {
  const b = asBuf(needle);
  let n = 0;
  let i = 0;
  while (true) {
    const idx = buf.indexOf(b, i);
    if (idx < 0) break;
    n++;
    i = idx + b.length;
  }
  return n;
}

function publicInfo(entry) {
  return {
    id: entry.id,
    client: entry.client,
    label: entry.label,
    detail: entry.detail,
    anchors: entry.anchors.map((a) => ({ from: a.from, to: a.to })),
  };
}

function status(entry) {
  const file = pickFile(entry);
  if (!file) return { ...publicInfo(entry), state: "missing", file: null };
  let buf;
  try {
    buf = fs.readFileSync(file);
  } catch (e) {
    return { ...publicInfo(entry), state: "missing", file, error: String((e && e.message) || e) };
  }
  let fromTotal = 0;
  let toTotal = 0;
  for (const a of entry.anchors) {
    fromTotal += countBytes(buf, a.from);
    toTotal += countBytes(buf, a.to);
  }
  const state = entry.unsupported ? "skipped" : toTotal > 0 && fromTotal === 0 ? "applied" : fromTotal > 0 ? "pending" : "skipped";
  return {
    ...publicInfo(entry),
    state,
    file,
    fromTotal,
    toTotal,
    running: isRunning(entry.processName),
    backup: fs.existsSync(file + BAK),
  };
}

/** Đọc header asar: 4 byte tại offset 12 là độ dài header, header bắt đầu từ 16. */
function readAsarHeader(buf) {
  const headerSize = buf.readUInt32LE(12);
  const start = 16;
  const json = JSON.parse(buf.slice(start, start + headerSize).toString("utf8"));
  return { headerSize, start, json };
}

function asarEntry(json, relPath) {
  let node = json;
  for (const seg of relPath.split("/")) {
    if (!node.files || !node.files[seg]) return null;
    node = node.files[seg];
  }
  return node;
}

/**
   asar có integrity: đổi nội dung đồng thời thay SHA256 trong header.
   Hash là 64 chữ số hex, thay cùng độ dài nên không đổi kích thước và offset của header.
   Hiện chỉ xử lý file một block (các file đích đều nhỏ hơn 4MB).
*/
function patchAsarIntegrity(out, entry) {
  const { headerSize, start, json } = readAsarHeader(out);
  const node = asarEntry(json, entry.asarPath);
  if (!node || !node.integrity) throw new Error("mục asar thiếu integrity: " + entry.asarPath);
  const ig = node.integrity;
  if (!Array.isArray(ig.blocks) || ig.blocks.length !== 1) {
    throw new Error("chưa hỗ trợ file nhiều block: blocks=" + (ig.blocks || []).length);
  }
  const contentStart = start + headerSize + Number(node.offset);
  const content = out.slice(contentStart, contentStart + Number(node.size));
  const oldHash = crypto.createHash("sha256").update(content).digest("hex");
  if (ig.hash !== oldHash) throw new Error("hash trong header không khớp nội dung file, từ chối thay đổi");

  let changed = 0;
  for (const a of entry.anchors) {
    if (a.from.length !== a.to.length) throw new Error("độ dài anchor không khớp: " + a.from);
    const from = asBuf(a.from);
    const to = asBuf(a.to);
    let i = 0;
    while (true) {
      const idx = content.indexOf(from, i);
      if (idx < 0) break;
      to.copy(content, idx);
      changed++;
      i = idx + to.length;
    }
  }
  if (!changed) throw new Error("anchor không khớp, lần này không sửa gì");

  const newHash = crypto.createHash("sha256").update(content).digest("hex");
  const oldBuf = Buffer.from(oldHash, "utf8");
  const newBuf = Buffer.from(newHash, "utf8");
  let hdrChanged = 0;
  let i = start;
  while (true) {
    const idx = out.indexOf(oldBuf, i);
    if (idx < 0 || idx >= start + headerSize) break;
    newBuf.copy(out, idx);
    hdrChanged++;
    i = idx + newBuf.length;
  }
  if (!hdrChanged) throw new Error("thay hash trong header thất bại");
  return { changed, hdrChanged, oldHash, newHash };
}

/** Áp dụng patch: sao lưu trước, rồi thay thế, ghi ra file tạm rồi thay nguyên tử. */
function apply(entry) {
  if (entry.unsupported) throw new Error("client này có kiểm tra toàn vẹn nhúng sẵn, patch byte sẽ làm khởi động thất bại, đã tắt");
  const file = pickFile(entry);
  if (!file) throw new Error("không tìm thấy file đích: " + (entry.files || []).join(" / "));
  if (isRunning(entry.processName)) {
    throw new Error("client đang chạy, file bị chiếm: hãy thoát hẳn " + entry.client + " rồi mới áp dụng");
  }
  const buf = fs.readFileSync(file);
  const out = Buffer.from(buf);
  let changed = 0;
  let hdrChanged = 0;

  if (entry.asarPath) {
    const r = patchAsarIntegrity(out, entry);
    changed = r.changed;
    hdrChanged = r.hdrChanged;
  } else {
    for (const a of entry.anchors) {
      if (a.from.length !== a.to.length) {
        throw new Error("độ dài anchor không khớp, từ chối thay thế: " + a.from + " -> " + a.to);
      }
      const from = asBuf(a.from);
      const to = asBuf(a.to);
      let i = 0;
      while (true) {
        const idx = out.indexOf(from, i);
        if (idx < 0) break;
        to.copy(out, idx);
        changed++;
        i = idx + to.length;
      }
    }
  }
  if (!changed) throw new Error("anchor không khớp: có thể client đã nâng cấp, lần này không sửa gì");

  const bak = file + BAK;
  if (!fs.existsSync(bak)) fs.copyFileSync(file, bak);
  const tmp = file + ".zerox.tmp";
  fs.writeFileSync(tmp, out);
  try {
    fs.renameSync(tmp, file);
  } catch (e) {
    try { fs.unlinkSync(tmp); } catch {}
    throw new Error("ghi thất bại (file có thể bị client chiếm): " + (e && e.message ? e.message : e));
  }
  return { file, changed, hdrChanged, backup: bak, sizeBefore: buf.length, sizeAfter: fs.statSync(file).size };
}

/** Khôi phục: đè bản sao lưu lên lại, giữ lại bản sao lưu. */
function revert(entry) {
  const file = pickFile(entry);
  if (!file) throw new Error("không tìm thấy file đích");
  const bak = file + BAK;
  if (!fs.existsSync(bak)) throw new Error("không có bản sao lưu, không thể khôi phục: " + bak);
  fs.copyFileSync(bak, file);
  return { file, restoredFrom: bak, size: fs.statSync(file).size };
}

module.exports = { patchTable, status, apply, revert, pickFile };
