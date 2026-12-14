#!/usr/bin/env node
/*
  Gói bản portable · quét thông tin nhạy cảm

  Mục đích: trước khi phát hành, xác nhận sản phẩm không chứa khóa / credential /
  private key / đường dẫn máy cục bộ, tránh bị GitHub secret scanning hoặc push
  protection chặn khi đẩy lên repo (hoặc thật sự rò rỉ).

  Cách dùng:
    node scripts/scan-secrets.mjs                       # mặc định quét release/win-unpacked
    node scripts/scan-secrets.mjs <thu-muc>             # quét thư mục chỉ định (vd thư mục đã giải nén của bản portable)
    node scripts/scan-secrets.mjs <thu-muc> --warn-only # chỉ báo cáo, không cảnh báo bằng exit code

  Exit code: trả về 1 khi phát hiện mục HIGH (--warn-only luôn trả 0).
*/
import { readFileSync, readdirSync, statSync } from "node:fs";
import { extname, join, relative, resolve } from "node:path";

const args = process.argv.slice(2);
const warnOnly = args.includes("--warn-only");
const target = resolve(args.find((a) => !a.startsWith("--")) || "release/win-unpacked");

/** Chỉ quét file dạng text; binary (dll/exe/jar/zip/ảnh/font) bỏ qua theo phần mở rộng. */
const TEXT_EXT = new Set([
  "", ".md", ".txt", ".json", ".jsonc", ".yml", ".yaml", ".toml", ".ini", ".cfg", ".conf",
  ".env", ".example", ".js", ".mjs", ".cjs", ".ts", ".tsx", ".jsx", ".py", ".ps1", ".psm1",
  ".bat", ".cmd", ".sh", ".java", ".kt", ".xml", ".html", ".css", ".scss", ".sql", ".properties",
  ".pem", ".key", ".crt", ".cer", ".cs", ".go", ".rs", ".rb", ".php", ".vue", ".svelte",
  ".map", ".lock", ".gitignore", ".gitattributes", ".npmrc", ".editorconfig",
]);
const MAX_BYTES = 8 * 1024 * 1024; // file text trên 8MB không đọc từng cái, tránh làm chậm quy trình phát hành

const RULES = [
  // ---- HIGH: credential thật / private key, trúng thì phải chặn lại ----
  { sev: "HIGH", name: "Anthropic API Key", re: /sk-ant-[A-Za-z0-9_-]{24,}/g },
  { sev: "HIGH", name: "OpenRouter API Key", re: /sk-or-v1-[A-Za-z0-9]{32,}/g },
  { sev: "HIGH", name: "Key kiểu OpenAI", re: /\bsk-[A-Za-z0-9]{32,}\b/g },
  { sev: "HIGH", name: "Context7 Key", re: /ctx7sk-[A-Za-z0-9-]{10,}/g },
  { sev: "HIGH", name: "GitHub Token", re: /\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b|\bgithub_pat_[A-Za-z0-9_]{20,}/g },
  { sev: "HIGH", name: "AWS Access Key", re: /\bAKIA[0-9A-Z]{16}\b/g },
  { sev: "HIGH", name: "Google API Key", re: /\bAIza[0-9A-Za-z_-]{30,}/g },
  { sev: "HIGH", name: "Slack Token", re: /\bxox[baprs]-[A-Za-z0-9-]{10,}/g },
  { sev: "HIGH", name: "GitLab Token", re: /\bglpat-[A-Za-z0-9_-]{15,}/g },
  // phải có phần thân base64 mới tính là private key thật; mã nguồn thư viện chỉ chứa literal "-----BEGIN ... KEY-----" thì không
  { sev: "HIGH", name: "khối private key", re: /-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----[\r\n]+[A-Za-z0-9+/=]{64}/g },
  { sev: "HIGH", name: "khối merchant key Alipay/WeChat", re: /\b(?:mch_?key|apiclient_?key)\s*[:=]\s*["'][^"']{16,}["']/gi },

  // ---- MEDIUM: có thể là credential, cũng có thể là ví dụ; cần người xác nhận ----
  { sev: "MEDIUM", name: "nghi Bearer / JWT", re: /Bearer\s+eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g },
  { sev: "MEDIUM", name: "literal JWT", re: /eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/g },
  { sev: "MEDIUM", name: "gán giá trị khóa", re: /(?:api[_-]?key|apikey|secret|password|passwd|access[_-]?token|auth[_-]?token)\s*[:=]\s*["'][^"'\s]{16,}["']/gi },
  { sev: "MEDIUM", name: "file .env thật", re: /^(?:[A-Z0-9_]{3,}_(?:KEY|TOKEN|SECRET|PASSWORD))=.{12,}$/gm },

  // ---- LOW: đường dẫn máy cục bộ / địa chỉ nội bộ, không tính rò rỉ nhưng lộ môi trường máy build ----
  { sev: "LOW", name: "đường dẫn tuyệt đối cục bộ", re: /[A-Za-z]:[\\/](?:Users|\u597d\u7528\u7684|\u9879\u76ee|rtyyyyy)[^\s"']{6,}/g },
  { sev: "LOW", name: "IP nội bộ", re: /\b(?:10|192\.168|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\.\d{1,3}\b/g },
];

/** Whitelist cho các "fixture test công khai của thư viện bên thứ ba upstream" chắc chắn: trúng nhưng không tính là vấn đề. */
const ALLOWLIST = [
  /node_modules[\\/]node_modules[\\/]jose[\\/]/,
  /cryptography[\\/]hazmat[\\/]primitives[\\/]serialization[\\/]ssh\.py$/,
  /pydantic_settings[\\/]sources[\\/]providers[\\/]secrets\.py$/,
  /\.env\.example$/,
];

function* walk(dir) {
  let entries = [];
  try {
    entries = readdirSync(dir, { withFileTypes: true });
  } catch {
    return;
  }
  for (const e of entries) {
    const full = join(dir, e.name);
    if (e.isDirectory()) yield* walk(full);
    else if (e.isFile()) yield full;
  }
}

const findings = [];
let scanned = 0;
let skipped = 0;

for (const file of walk(target)) {
  const ext = extname(file).toLowerCase();
  if (!TEXT_EXT.has(ext)) {
    skipped++;
    continue;
  }
  let size = 0;
  try {
    size = statSync(file).size;
  } catch {
    continue;
  }
  if (size > MAX_BYTES) {
    skipped++;
    continue;
  }
  let text = "";
  try {
    text = readFileSync(file, "utf8");
  } catch {
    skipped++;
    continue;
  }
  scanned++;
  const rel = relative(target, file);
  for (const rule of RULES) {
    rule.re.lastIndex = 0;
    const hits = text.match(rule.re);
    if (!hits || hits.length === 0) continue;
    if (ALLOWLIST.some((a) => a.test(rel)) && rule.sev !== "HIGH") continue;
    findings.push({
      sev: rule.sev,
      name: rule.name,
      file: rel,
      count: hits.length,
      sample: String(hits[0]).replace(/\s+/g, " ").slice(0, 120),
    });
  }
}

const order = { HIGH: 0, MEDIUM: 1, LOW: 2 };
findings.sort((a, b) => order[a.sev] - order[b.sev] || a.file.localeCompare(b.file));

console.log(`\n=== quét thông tin nhạy cảm: ${target} ===`);
console.log(`đã quét ${scanned} file text, bỏ qua ${skipped} file không phải text/quá lớn\n`);

if (findings.length === 0) {
  console.log("không phát hiện dấu vết khóa / credential / đường dẫn cục bộ nào.");
} else {
  for (const sev of ["HIGH", "MEDIUM", "LOW"]) {
    const group = findings.filter((f) => f.sev === sev);
    if (group.length === 0) continue;
    console.log(`--- ${sev} (${group.length}) ---`);
    for (const f of group) {
      console.log(`  [${f.name}] ${f.file}  x${f.count}\n      ${f.sample}`);
    }
    console.log("");
  }
}

const high = findings.filter((f) => f.sev === "HIGH").length;
const medium = findings.filter((f) => f.sev === "MEDIUM").length;
console.log(`tổng: HIGH ${high} · MEDIUM ${medium} · LOW ${findings.length - high - medium}`);
if (high > 0) {
  console.log("có mục nguy hiểm cao —— hãy xử lý trước khi đẩy repo (xóa credential thật, hoặc xác nhận là fixture test upstream rồi thêm whitelist).");
  if (!warnOnly) process.exit(1);
}
