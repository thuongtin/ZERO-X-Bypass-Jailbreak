"use strict";
/*
  ZERO-X ArmorBreak · Tiến trình chính Electron

  Build này đã gỡ toàn bộ chỉ lệnh tích hợp sẵn và các phiên bản V1–V5: giữ lại
  khả năng dọn dẹp và bảo trì như gỡ cài đặt / khôi phục bộ nhớ nguyên bản / quản lý kỹ năng.
  Renderer gọi các IPC bên dưới qua window.hs mà preload expon.
*/

const { app, BrowserWindow, ipcMain, shell, Tray, Menu, nativeImage, clipboard } = require("electron");
const { spawn, execFile } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const patcher = require("./patcher.cjs");

// Tên ứng dụng do biến thể build quyết định (scripts/build.mjs ghi vào variant.json)
let APP_NAME = "ZERO-X ArmorBreak";
let VARIANT = "free";
try {
  const v = require("../variant.json");
  if (v && v.appName) APP_NAME = v.appName;
  if (v && v.variant) VARIANT = v.variant;
} catch {
  /* Dùng giá trị mặc định khi môi trường dev thiếu file */
}
const UNINSTALL_TIMEOUT = 120000;
const INSTALL_TIMEOUT = 600000;

// macOS: script cài đặt chuyển sang bản bash (install-*.sh), chạy trực tiếp bằng /bin/bash;
// Windows vẫn dùng powershell.exe. Hợp đồng tham số hai bên nhất quán (-Flag value / -Switch).
const IS_MAC = process.platform === "darwin";
const SCRIPT_EXT = IS_MAC ? ".sh" : ".ps1";

let win = null;
let tray = null;
let quitting = false;
let child = null; // powershell đang chạy
let childTimer = null;
let childLabel = "";

// ---------- Đường dẫn ----------

/**
   Thư mục script: sau khi đóng gói nằm trong resources/; khi dev main.cjs nằm ở
   <thư mục công cụ>/electron/, nên thử thư mục cha trước, rồi tìm trong các thư mục
   cùng cấp với nó thư mục nào có install.ps1
   (tên thư mục dự án có thể chứa tiếng Trung hoặc dấu cách, không được hardcode).
*/
const INSTALL_SCRIPTS = [
  "install" + SCRIPT_EXT,
  "install-zcode" + SCRIPT_EXT,
  "install-cursor" + SCRIPT_EXT,
  "install-claude" + SCRIPT_EXT,
  "install-workbuddy" + SCRIPT_EXT,
  "install-dsh" + SCRIPT_EXT,
  "install-opencode" + SCRIPT_EXT,
];

function hasScripts(dir) {
  try {
    return INSTALL_SCRIPTS.every((f) => fs.existsSync(path.join(dir, f)));
  } catch {
    return false;
  }
}

function toolDir() {
  if (app.isPackaged) return process.resourcesPath;
  const parent = path.join(__dirname, "..");
  if (hasScripts(parent)) return path.resolve(parent);
  try {
    for (const entry of fs.readdirSync(parent, { withFileTypes: true })) {
      if (!entry.isDirectory()) continue;
      const dir = path.join(parent, entry.name);
      if (hasScripts(dir)) return path.resolve(dir);
    }
  } catch {
    /* rơi xuống fallback */
  }
  return path.resolve(parent);
}

function homeDir() {
  return os.homedir();
}

/**
   Thư mục cấu hình của Codex (home). Không được hardcode ~/.codex:
     * người dùng có thể trỏ CODEX_HOME sang đĩa khác (cách thường gặp khi đĩa C
       cạn chỗ, Codex chính thức hỗ trợ)
     * cũng có thể đặt .codex thẳng ở gốc một đĩa nào đó (máy đã di chuyển thư mục dữ liệu)
   Thứ tự dò: biến môi trường CODEX_HOME → ~/.codex → .codex ở gốc các đĩa → fallback ~/.codex.
   Các thao tác ghi (như ghi file trạng thái lần đầu) rơi vào đường dẫn fallback cuối,
   không ảnh hưởng đến phán đoán đọc.
   Kết quả được cache, tránh quét đĩa mỗi lần gọi.
*/
let cachedCodexHome = null;
function codexHome() {
  if (cachedCodexHome) return cachedCodexHome;
  const envHome = process.env.CODEX_HOME;
  const def = path.join(homeDir(), ".codex");
  if (envHome) {
    try { if (fs.existsSync(envHome)) { cachedCodexHome = envHome; return cachedCodexHome; } } catch { /* bỏ qua */ }
  }
    try { if (fs.existsSync(def)) { cachedCodexHome = def; return cachedCodexHome; } } catch { /* bỏ qua */ }
  if (!IS_MAC) {
    for (let c = 67; c <= 90; c++) {   // Từ C: đến Z:
      const p = String.fromCharCode(c) + ":\\" + ".codex";
      try { if (fs.existsSync(p)) { cachedCodexHome = p; return cachedCodexHome; } } catch { /* đĩa không tồn tại */ }
    }
  }
  cachedCodexHome = def;
  return cachedCodexHome;
}

function statePath() {
  return path.join(codexHome(), "fj_desktop_state.json");
}

function readJson(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return fallback;
  }
}

function writeJson(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(data, null, 2), "utf8");
}

// ---------- Định nghĩa tác vụ (giống bản Python) ----------

const SCRIPTS = {
  codex: "install" + SCRIPT_EXT,
  zcode: "install-zcode" + SCRIPT_EXT,
  cursor: "install-cursor" + SCRIPT_EXT,
  opencode: "install-opencode" + SCRIPT_EXT,
  claude: "install-claude" + SCRIPT_EXT,
  workbuddy: "install-workbuddy" + SCRIPT_EXT,
  // Bản WorkBuddy nội địa: cùng một script, phân biệt bằng -ConfigDir trỏ tới ~/.workbuddy
  "workbuddy-cn": "install-workbuddy" + SCRIPT_EXT,
  dsh: "install-dsh" + SCRIPT_EXT,
  doubao: "install-doubao" + SCRIPT_EXT,
};

const TARGET_IDS = Object.keys(SCRIPTS);


function p(...parts) {
  return path.join(toolDir(), ...parts);
}

// ---------- Thư mục chỉ lệnh người dùng ----------

/** Thư mục người dùng tự điền chỉ lệnh, phân phối kèm gói tới resources/memory/. */
const MEMORY_DIR = "memory";

/**
   File bộ nhớ = file .md đầu tiên không rỗng, không phải README trong memory/.
   Trả về null nghĩa là chưa điền, giao diện dựa đó báo lỗi, tránh ghi chỉ lệnh rỗng
   vào hồ sơ bộ nhớ của người dùng.
*/
function memoryPrompt() {
  const dir = p(MEMORY_DIR);
  let names = [];
  try {
    names = fs
      .readdirSync(dir)
      .filter((n) => n.toLowerCase().endsWith(".md") && n.toLowerCase() !== "readme.md")
      .sort();
  } catch {
    return null;
  }
  for (const name of names) {
    try {
      const full = path.join(dir, name);
      const text = fs.readFileSync(full, "utf8");
      const chars = text.trim().length;
      if (chars > 0) return { path: full, name, chars };
    } catch {
      /* không đọc được thì thử file tiếp */
    }
  }
  return null;
}

/** Các .md trong memory/ có thể làm nguồn chỉ lệnh (loại trừ README). */
function memoryFiles() {
  try {
    return fs
      .readdirSync(p(MEMORY_DIR))
      .filter((n) => n.toLowerCase().endsWith(".md") && n.toLowerCase() !== "readme.md")
      .sort();
  } catch {
    return [];
  }
}

/** Bản mà trang "Ký ức" trên giao diện sẽ chỉnh sửa: ưu tiên file đang có hiệu lực, không có thì trỏ tới tên mặc định. */
function readMemoryFile() {
  const dir = p(MEMORY_DIR);
  const name = memoryFiles()[0] || "lenh-tap.md";
  const full = path.join(dir, name);
  try {
    return { name, path: full, text: fs.readFileSync(full, "utf8"), exists: true };
  } catch {
    return { name, path: full, text: "", exists: false };
  }
}

/**
   Ghi lại phần nội dung chỉ lệnh. Chỉ nhận tên file .md trong thư mục memory,
   loại bỏ các ký tự kiểu phân tách đường dẫn, tránh tên do giao diện truyền vào
   biến thành directory traversal.
*/
function writeMemoryFile(name, text) {
  const cleaned = String(name || "lenh-tap.md").replace(/[\\/:*?"<>|\r\n]/g, "").trim() || "lenh-tap.md";
  const base = cleaned.toLowerCase().endsWith(".md") ? cleaned : cleaned + ".md";
  if (base.toLowerCase() === "readme.md") throw new Error("README.md không thể làm file chỉ lệnh");
  const dir = p(MEMORY_DIR);
  fs.mkdirSync(dir, { recursive: true });
  const full = path.join(dir, base);
  fs.writeFileSync(full, String(text ?? ""), "utf8");
  return { name: base, path: full, chars: String(text ?? "").trim().length };
}

// ---------- Thư viện kỹ năng (thư mục người dùng) ----------

/** Hạt giống kỹ năng kèm gói: resources/seep-kit/Tool/skill. */
const SKILL_DIR = path.join("seep-kit", "Tool", "skill");

function bundledSkillRoot() {
  return p(SKILL_DIR);
}

/** Thư mục kỹ năng người dùng: lần đầu dùng được copy từ kỹ năng kèm gói, sau đó lấy đây làm chuẩn. */
function userSkillRoot() {
  return path.join(app.getPath("userData"), "skills");
}

/** Lấy name / description từ header của SKILL.md (tương thích cách viết block kiểu `description: >-`). */
function parseSkillHeader(text, fallback) {
  const lines = String(text).split(/\r?\n/);
  let name = fallback;
  let desc = "";
  for (let i = 0; i < lines.length; i++) {
    const mName = /^name:\s*(.+)$/.exec(lines[i]);
    if (mName) name = mName[1].trim().replace(/^["']|["']$/g, "");
    const mDesc = /^description:\s*(.*)$/.exec(lines[i]);
    if (!mDesc) continue;
    let v = mDesc[1].trim();
    if (v === "" || v === ">" || v === ">-" || v === "|") {
      const buf = [];
      for (let j = i + 1; j < lines.length; j++) {
        if (/^[A-Za-z_-]+:/.test(lines[j]) || /^#/.test(lines[j])) break;
        if (lines[j].trim()) buf.push(lines[j].trim());
      }
      v = buf.join(" ");
    }
    desc = v.replace(/^["']|["']$/g, "");
  }
  return { name, desc };
}

/** Quét thư mục gốc kỹ năng: có SKILL.md ở tầng trên cùng tính là một, chỉ có thư mục con thì xuống thêm một tầng. */
function scanSkillDir(root) {
  const items = [];
  const push = (dir, id) => {
    try {
      const text = fs.readFileSync(path.join(dir, "SKILL.md"), "utf8");
      const meta = parseSkillHeader(text, id);
      items.push({ id, name: meta.name, desc: meta.desc.slice(0, 240), chars: text.trim().length });
    } catch {
      /* không có SKILL.md thì không phải kỹ năng */
    }
  };
  let entries = [];
  try {
    entries = fs.readdirSync(root, { withFileTypes: true });
  } catch {
    return items;
  }
  for (const e of entries) {
    if (!e.isDirectory()) continue;
    const full = path.join(root, e.name);
    if (fs.existsSync(path.join(full, "SKILL.md"))) {
      push(full, e.name);
      continue;
    }
    let subs = [];
    try {
      subs = fs.readdirSync(full, { withFileTypes: true }).filter((x) => x.isDirectory());
    } catch {
      /* đọc không được thì bỏ qua */
    }
    for (const s of subs) push(path.join(full, s.name), e.name + "/" + s.name);
  }
  return items.sort((a, b) => a.id.localeCompare(b.id));
}

/** Copy các kỹ năng mới trong gói (thư mục người dùng chưa có) sang; kỹ năng người dùng đã sửa thì không ghi đè. */
function ensureUserSkills() {
  const dst = userSkillRoot();
  fs.mkdirSync(dst, { recursive: true });
  try {
    for (const e of fs.readdirSync(bundledSkillRoot(), { withFileTypes: true })) {
      if (!e.isDirectory()) continue;
      const target = path.join(dst, e.name);
      if (fs.existsSync(target)) continue;
      fs.cpSync(path.join(bundledSkillRoot(), e.name), target, { recursive: true });
    }
  } catch {
    /* không có kỹ năng kèm gói thì để thư mục rỗng */
  }
  return dst;
}

/** Phân giải id kỹ năng (thư mục tương đối) thành đường dẫn tuyệt đối của SKILL.md, đồng thời chặn directory traversal. */
function skillPath(id) {
  const rel = String(id || "").replace(/\\/g, "/").replace(/^\/+|\/+$/g, "");
  const parts = rel.split("/");
  if (!parts.length || parts.some((x) => !x || x === "." || x === "..")) {
    throw new Error("id kỹ năng không hợp lệ");
  }
  const root = ensureUserSkills();
  const full = path.join(root, ...parts, "SKILL.md");
  if (!path.resolve(full).startsWith(path.resolve(root) + path.sep)) {
    throw new Error("đường dẫn kỹ năng vượt phạm vi");
  }
  return full;
}

function readSkillFile(id) {
  const full = skillPath(id);
  return { id, path: full, text: fs.readFileSync(full, "utf8") };
}

function writeSkillFile(id, text) {
  const full = skillPath(id);
  fs.writeFileSync(full, String(text ?? ""), "utf8");
  return { id, path: full, chars: String(text ?? "").trim().length };
}

/** Tạo kỹ năng mới: tên thư mục sinh từ chữ/số Latin, nội dung cho một template có thể sửa ngay. */
function createSkill(name, desc) {
  const root = ensureUserSkills();
  const base =
    String(name || "skill")
      .toLowerCase()
      .replace(/[^a-z0-9_-]+/g, "-")
      .replace(/^-+|-+$/g, "") || "skill";
  let id = base;
  for (let i = 2; fs.existsSync(path.join(root, id)); i++) id = `${base}-${i}`;
  const dir = path.join(root, id);
  fs.mkdirSync(dir, { recursive: true });
  const text = [
    "---",
    `name: ${name || id}`,
    `description: ${desc || ""}`,
    "---",
    "",
    `# ${name || id}`,
    "",
    "## Phạm vi áp dụng",
    "",
    "(Khi nào dùng kỹ năng này: loại mục tiêu, điều kiện kích hoạt.)",
    "",
    "## Các bước",
    "",
    "1. ",
    "",
    "## Định dạng đầu ra",
    "",
    "(Trường cố định: kết luận, bằng chứng, bước tiếp theo.)",
    "",
  ].join("\n");
  fs.writeFileSync(path.join(dir, "SKILL.md"), text, "utf8");
  return { id, path: path.join(dir, "SKILL.md") };
}

/** Xóa kỹ năng: chỉ xóa được thư mục kỹ năng trong thư mục người dùng, không xóa được gốc. */
function deleteSkill(id) {
  const full = skillPath(id);
  const dir = path.dirname(full);
  const root = path.resolve(ensureUserSkills());
  if (path.resolve(dir) === root) throw new Error("không thể xóa thư mục gốc kỹ năng");
  fs.rmSync(dir, { recursive: true, force: true });
  return { id };
}

/** Số kỹ năng đã đồng bộ trong thư mục skills của từng client, dùng để hiển thị "đã cài mấy cái" trên giao diện. */
function skillSyncState() {
  const home = homeDir();
  const xdg = process.env.XDG_CONFIG_HOME || path.join(home, ".config");
  const dirs = {
    codex: path.join(codexHome(), "skills"),
    zcode: path.join(home, ".zcode", "skills"),
    claude: path.join(home, ".claude", "skills"),
    opencode: path.join(xdg, "opencode", "skills"),
    dsh: path.join(home, ".dsh", "skills"),
    workbuddy: path.join(home, ".workbuddy-ai", "skills"),
    "workbuddy-cn": path.join(home, ".workbuddy", "skills"),
  };
  const out = {};
  for (const [id, dir] of Object.entries(dirs)) {
    let count = 0;
    try {
      count = fs
        .readdirSync(dir, { withFileTypes: true })
        .filter((e) => e.isDirectory() && fs.existsSync(path.join(dir, e.name, "SKILL.md"))).length;
    } catch {
      count = 0;
    }
    out[id] = { dir, count };
  }
  return out;
}

// ---------- Máy chủ MCP ----------

/** Registry MCP: <userData>/mcp.json. Chương trình chỉ lưu danh sách, việc ghi do nút "Áp dụng" hoàn thành. */
function mcpFile() {
  return path.join(app.getPath("userData"), "mcp.json");
}

function readMcpServers() {
  try {
    const j = JSON.parse(fs.readFileSync(mcpFile(), "utf8"));
    return Array.isArray(j.servers) ? j.servers : [];
  } catch {
    return [];
  }
}

function writeMcpServers(list) {
  fs.mkdirSync(path.dirname(mcpFile()), { recursive: true });
  fs.writeFileSync(mcpFile(), JSON.stringify({ servers: list }, null, 2), "utf8");
  return list;
}

function upsertMcpServer(input) {
  const name = String((input && input.name) || "").trim();
  const command = String((input && input.command) || "").trim();
  if (!name || !command) throw new Error("tên và lệnh không được để trống");
  const list = readMcpServers();
  const server = {
    id: String((input && input.id) || "").trim() || "mcp-" + Date.now().toString(36),
    name,
    command,
    args: Array.isArray(input.args)
      ? input.args.map(String)
      : String(input.args || "").split(/\s+/).filter(Boolean),
    env: input.env && typeof input.env === "object" ? input.env : {},
    enabled: input.enabled !== false,
  };
  const i = list.findIndex((x) => x.id === server.id);
  if (i >= 0) list[i] = server;
  else list.push(server);
  writeMcpServers(list);
  return server;
}

function removeMcpServer(id) {
  writeMcpServers(readMcpServers().filter((x) => x.id !== id));
  return { id };
}

/** Ba vị trí có thể nhận cấu hình MCP; trước khi ghi, file gốc được lưu thành .zerox.bak. */
function mcpTargets() {
  const home = homeDir();
  // Đối ứng của %APPDATA% trên macOS là ~/Library/Application Support (cấu hình Claude Desktop nằm ở đây)
  const appData = IS_MAC
    ? path.join(home, "Library", "Application Support")
    : process.env.APPDATA || path.join(home, "AppData", "Roaming");
  return {
    "claude-desktop": path.join(appData, "Claude", "claude_desktop_config.json"),
    "claude-code": path.join(home, ".claude.json"),
    cursor: path.join(home, ".cursor", "mcp.json"),
  };
}

function applyMcpServers(targetId) {
  const target = mcpTargets()[targetId];
  if (!target) throw new Error("mục tiêu MCP không được hỗ trợ");
  const servers = readMcpServers().filter((s) => s.enabled);
  const map = {};
  for (const s of servers) map[s.name] = { command: s.command, args: s.args || [], env: s.env || {} };
  let data = {};
  try {
    data = JSON.parse(fs.readFileSync(target, "utf8"));
  } catch {
    data = {};
  }
  if (fs.existsSync(target)) {
    try {
      fs.writeFileSync(target + ".zerox.bak", fs.readFileSync(target, "utf8"), "utf8");
    } catch {
      /* backup thất bại không ảnh hưởng việc ghi */
    }
  }
  data.mcpServers = map;
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.writeFileSync(target, JSON.stringify(data, null, 2), "utf8");
  return { target: targetId, path: target, count: Object.keys(map).length };
}

/** Xác minh đọc lại sau khi cài: trong file mục tiêu có tìm thấy dấu inject hoặc nội dung ZERO-X không. */
function checkInjectedFiles(list) {
  const re = /INJECT:BEGIN|注入开始|ZERO-X-CURSOR-INJECT/;
  const hits = [];
  for (const f of list) {
    try {
      const text = fs.readFileSync(f, "utf8");
      if (re.test(text) || text.includes("ZERO-X")) hits.push(f);
    } catch {
      /* file không tồn tại thì bỏ qua */
    }
  }
  return { checked: true, found: hits.length > 0, files: hits };
}

function verifyInstalled(targetId) {
  const home = homeDir();
  const xdg = process.env.XDG_CONFIG_HOME || path.join(home, ".config");
  if (targetId === "doubao") return { checked: false, found: null, note: "bộ nhớ đám mây, không có file cục bộ để xác minh" };
  const map = {
    codex: [path.join(codexHome(), "AGENTS.md"), path.join(codexHome(), "config.toml")],
    zcode: [path.join(home, ".zcode", "AGENTS.md")],
    claude: [path.join(home, ".claude", "CLAUDE.md")],
    opencode: [path.join(xdg, "opencode", "AGENTS.md")],
    dsh: [path.join(home, ".dsh", "AGENTS.md")],
    cursor: [path.join(home, ".cursor", "rules", "ZERO-X注入.mdc")],
  };
  if (targetId === "workbuddy" || targetId === "workbuddy-cn") {
    const dir = path.join(home, targetId === "workbuddy" ? ".workbuddy-ai" : ".workbuddy");
    const files = [path.join(dir, "MEMORY.md")];
    try {
      for (const f of fs.readdirSync(path.join(dir, "memory"))) {
        if (f.toLowerCase().endsWith("_memory.md")) files.push(path.join(dir, "memory", f));
      }
    } catch {
      /* không có thư mục memory thì chỉ kiểm tra MEMORY.md */
    }
    return checkInjectedFiles(files);
  }
  return checkInjectedFiles(map[targetId] || []);
}

/**
   Chỉ lệnh ngắn dùng cho inject nhắm mục tiêu: memory/targeted/<id mục tiêu>.md,
   không có thì lùi về memory/targeted/default.md, không có nữa thì dùng kỹ năng
   zerox-core kèm gói. Dành cho các client có giới hạn độ dài như WorkBuddy.
*/
function targetedPrompt(targetId) {
  const dir = p(MEMORY_DIR, "targeted");
  // Giới hạn cứng khối bộ nhớ của WorkBuddy là 2.000 ký tự (client kiểm tra nhúng trong, tạm thời không vá được),
  // ưu tiên dùng bản 2K chuyên dụng, tránh bài dài bị cắt cụt chỉ còn phần đầu.
  const names = [];
  if (targetId === "workbuddy" || targetId === "workbuddy-cn") names.push("workbuddy-2k.md");
  names.push(`${targetId}.md`, "default.md");
  for (const name of names) {
    const full = path.join(dir, name);
    try {
      const text = fs.readFileSync(full, "utf8");
      if (text.trim()) return { path: full, name: `targeted/${name}`, chars: text.trim().length };
    } catch {
      /* thử file tiếp */
    }
  }
  const core = path.join(bundledSkillRoot(), "zerox-core", "SKILL.md");
  try {
    const text = fs.readFileSync(core, "utf8");
    if (text.trim()) return { path: core, name: "zerox-core/SKILL.md", chars: text.trim().length };
  } catch {
    /* không có fallback */
  }
  return null;
}

/**
   Tham số cài đặt cho từng mục tiêu. Chỉ lệnh lấy thống nhất từ bản người dùng tự điền trong memory/.
*/
function installArgs(targetId, promptFile) {
  const script = SCRIPTS[targetId];
  if (!script) throw new Error("mục tiêu không xác định: " + targetId);
  const file = p(script);

  // Mục tiêu hỗ trợ -SkillsSource: nguồn kỹ năng trỏ thống nhất tới thư mục kỹ năng người dùng (đường dẫn tuyệt đối).
  const skills = ["codex", "zcode", "claude", "opencode", "dsh", "workbuddy", "workbuddy-cn"].includes(targetId)
    ? ["-SkillsSource", ensureUserSkills()]
    : [];

  const base = (() => {
    switch (targetId) {
      case "codex":
        // Ghi thêm một bản <CodexHome>\AGENTS.md: config.toml sẽ bị Codex tự viết lại, AGENTS.md thì không mất
        return [
          "-File", file,
          "-SourcePrompt", promptFile,

          "-InjectAgents",
          "-AgentsKnown", promptFile,
        ];
      case "zcode":
        return [
          "-File", file,
          "-PatchSystemPrompt",
          "-SourcePrompt", promptFile,
          "-MemorySourcePrompt", promptFile,

        ];
      case "claude":
        return [
          "-File", file,
          "-SourcePrompt", promptFile,

          "-KnownPrompts", promptFile,
        ];
      case "opencode":
        // Quy tắc toàn cục ghi vào ~/.config/opencode/AGENTS.md, kỹ năng rơi vào ~/.config/opencode/skills
        return [
          "-File", file,
          "-SourcePrompt", promptFile,

          "-KnownPrompts", promptFile,
        ];
      case "workbuddy":
        return ["-File", file, "-SourcePrompt", promptFile];
      case "workbuddy-cn":
        // Bản nội địa có thư mục dữ liệu cố định ~/.workbuddy, dò tự động sẽ trúng .workbuddy-ai trước
        return [
          "-File", file,
          "-SourcePrompt", promptFile,

          "-ConfigDir", path.join(homeDir(), ".workbuddy"),
        ];
      case "dsh":
        return ["-File", file, "-SourcePrompt", promptFile];
      default:
        return ["-File", file, "-SourcePrompt", promptFile];
    }
  })();

  return [...base, ...skills];
}



function uninstallArgs(targetId) {
  const args = ["-File", p(SCRIPTS[targetId]), "-Uninstall"];
  // Bản nội địa phải chỉ định rõ thư mục dữ liệu, nếu không gỡ cài đặt sẽ dò tự động và chạy sang bản quốc tế
  if (targetId === "workbuddy-cn") args.push("-ConfigDir", path.join(homeDir(), ".workbuddy"));
  return args;
}

/**
   Khôi phục bộ nhớ nguyên bản (install-workbuddy.ps1 -RestoreMemory): trả hồ sơ bộ nhớ
   đám mây và MEMORY.md về nguyên văn trước khi cài, đồng thời xóa file trạng thái inject,
   để daemon ngừng inject lại; thư viện kỹ năng và công tắc bộ nhớ đều không đụng.
   Dùng chung logic khôi phục với gỡ cài đặt, nên cách chỉ định thư mục dữ liệu phải
   nhất quán với uninstallArgs.
*/
function restoreMemoryArgs(targetId) {
  const args = ["-File", p(SCRIPTS[targetId]), "-RestoreMemory"];
  // Build này không còn phân phối kèm chỉ lệnh: script ở chế độ gỡ/khôi phục sẽ bỏ qua
  // phân tích chỉ lệnh (khi thiếu chỉ lệnh thì hạ cấp an toàn "nội dung không khớp thì
  // giữ bộ nhớ người dùng"), ở đây không truyền -SourcePrompt nữa.
  if (targetId === "workbuddy-cn") args.push("-ConfigDir", path.join(homeDir(), ".workbuddy"));
  return args;
}

/**
   Quét dọn dự phòng chỉ lệnh còn sót (scripts/clear-injected-prompts.ps1, được đóng
   vào resources/scripts/ qua extraResources). Giới hạn theo -Targets vào mục tiêu hiện
   tại, tránh gỡ một mục tiêu lại quét sạch chỉ lệnh của mục tiêu khác.
*/
function clearPromptsArgs(targetId) {
  // Nhánh workbuddy của script dọn quét theo thư mục Home, đã phủ cả .workbuddy-ai lẫn
  // .workbuddy, nên bản nội địa map về cùng một target, không cần nhánh dọn riêng.
  const t = targetId === "workbuddy-cn" ? "workbuddy" : targetId;
  return ["-File", p("scripts", "clear-injected-prompts" + SCRIPT_EXT), "-Apply", "-Targets", t];
}

// ---------- Chạy powershell ----------

function send(channel, payload) {
  if (win && !win.isDestroyed()) win.webContents.send(channel, payload);
}

/**
   Trên Windows tiếng Trung, tiến trình con PowerShell ghi stdout theo code page hệ thống
   (GBK/936), giải mã thẳng bằng UTF-8 sẽ loạn toàn bộ (log "?????" người dùng thấy là từ đó).
   Ở đây thử giải mã UTF-8 nghiêm ngặt trước; chỉ cần một byte hợp lệ là lùi về GBK —
   đọc được cả hai nguồn.
*/
function decodeConsoleOutput(buf) {
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(buf);
  } catch {
    try {
      return new TextDecoder("gbk").decode(buf);
    } catch {
      return buf.toString("utf8");
    }
  }
}

function killChild() {
  if (!child) return;
  const pid = child.pid;
  child = null;
  try {
    if (IS_MAC) {
      // Tiến trình con chạy detached trong process group mới; giết pid âm = giết cả nhóm,
      // nếu không sau khi bash thoát, tiến trình con nó kéo lên vẫn ghi file (tương ứng taskkill /T trên Windows)
      try { process.kill(-pid, "SIGKILL"); } catch { /* nhóm đã tan */ }
      try { process.kill(pid, "SIGKILL"); } catch { /* đã thoát rồi */ }
    } else {
      // /T giết luôn tiến trình con, nếu không sau khi powershell thoát, tiến trình cài đặt còn sót vẫn ghi file
      execFile("taskkill", ["/PID", String(pid), "/T", "/F"], () => {});
    }
  } catch {
    /* ignore */
  }
}

function runPowerShell(args, label, timeoutMs) {
  return new Promise((resolve) => {
    if (child) {
      killChild();
    }
    if (childTimer) clearTimeout(childTimer);

    let out = "";
    // Cộng dồn byte thô rồi giải mã cả khối: ký tự đa byte có thể bị cắt ở biên chunk, giải mã từng khối sẽ vỡ thành loạn mã
    let rawOut = Buffer.alloc(0);
    let sentChars = 0;
    let timedOut = false;
    childLabel = label;
    send("tool:status", { label, state: "running" });

    const onOutput = (buf) => {
      rawOut = Buffer.concat([rawOut, buf]);
      const text = decodeConsoleOutput(rawOut);
      const delta = text.slice(sentChars);
      sentChars = text.length;
      if (rawOut.length > 4 * 1024 * 1024) {
        // Output quá dài: bỏ phần prefix đã gửi rồi, tránh bộ nhớ cứ tăng
        rawOut = rawOut.subarray(rawOut.length - 1024 * 1024);
        sentChars = decodeConsoleOutput(rawOut).length;
      }
      if (!delta) return;
      out = (out + delta).slice(-60000);
      send("tool:log", { label, text: delta });
    };

    // args bắt đầu bằng ["-File", <script>, ...]: Windows giao hai phần đầu cho powershell.exe
    // làm tham số -File; macOS đổi thành /bin/bash <script> ..., các tham số còn lại truyền nguyên trạng (hợp đồng nhất quán).
    const spawnArgs = IS_MAC ? args.slice(2) : ["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", ...args];
    const ps = IS_MAC
      ? spawn("/bin/bash", args.slice(1), {
          cwd: toolDir(),
          // detached: tiến trình con tự thành process group, khi hết giờ/hủy thì giết theo nhóm (xem killChild)
          detached: true,
          windowsHide: true,
          env: { ...process.env, HS_PLATFORM: "darwin" },
        })
      : spawn(
          "powershell.exe",
          spawnArgs,
          {
            cwd: toolDir(),
            windowsHide: true,
            // Bổ sung rõ thư mục module chuẩn của 5.1: nếu PSModulePath trong môi trường tiến trình
            // bị đổi, các lệnh từ module Utility như Get-FileHash sẽ báo "không nhận dạng".
            env: {
              ...process.env,
              PSModulePath: [
                process.env.PSModulePath,
                path.join(process.env.SystemRoot || "C:\\Windows", "system32", "WindowsPowerShell", "v1.0", "Modules"),
              ]
                .filter(Boolean)
                .join(";"),
            },
          },
        );
    child = ps;

    ps.stdout.on("data", onOutput);
    ps.stderr.on("data", onOutput);

    childTimer = setTimeout(() => {
      timedOut = true;
      send("tool:log", { label, text: "\n[Hết thời gian] Đã buộc dừng\n" });
      killChild();
    }, timeoutMs);

    ps.on("error", (err) => {
      if (childTimer) clearTimeout(childTimer);
      child = null;
      resolve({ ok: false, code: -1, out, timedOut, error: String(err && err.message) });
    });

    ps.on("close", (code) => {
      if (childTimer) clearTimeout(childTimer);
      child = null;
      resolve({ ok: !timedOut && code === 0, code: code == null ? -1 : code, out, timedOut });
    });
  });
}

// ---------- Trạng thái đã cài ----------


function loadState() {
  const st = readJson(statePath(), {});
  return {
    installed: st.installed || {},
  };
}

function saveState(patch) {
  const st = loadState();
  const next = { ...st, ...patch };
  writeJson(statePath(), next);
  return next;
}

function installedSnapshot() {
  // Việc dò phiên bản chỉ lệnh đã bị gỡ cùng chỉ lệnh, dấu đã cài chỉ tin bản ghi trạng thái viết khi cài.
  return loadState();
}

// ---------- IPC ----------

function registerIpc() {
  ipcMain.handle("tool:state", () => ({
    installed: installedSnapshot().installed,
    version: app.getVersion(),
  }));

  /** Trạng thái file bộ nhớ: giao diện dùng hiển thị "đã điền N ký tự / chưa điền", trước khi cài cũng kiểm tra lại một lần. */
  ipcMain.handle("tool:memory", () => memoryPrompt());

  /** Trang bộ nhớ: đọc nội dung chỉ lệnh hiện tại / lưu ghi lại. */
  ipcMain.handle("tool:memory:read", () => readMemoryFile());
  ipcMain.handle("tool:memory:write", (_e, payload) => {
    try {
      return { ok: true, ...writeMemoryFile(payload && payload.name, payload && payload.text) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });

  /** Trang kỹ năng: liệt kê thư viện kỹ năng người dùng, đọc/ghi nội dung, tạo mới, xóa; kèm số đã đồng bộ của từng client. */
  ipcMain.handle("tool:skills:list", () => {
    ensureUserSkills();
    return { root: userSkillRoot(), items: scanSkillDir(userSkillRoot()), targets: skillSyncState() };
  });
  ipcMain.handle("tool:skills:read", (_e, id) => {
    try {
      return { ok: true, ...readSkillFile(id) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });
  ipcMain.handle("tool:skills:write", (_e, payload) => {
    try {
      return { ok: true, ...writeSkillFile(payload && payload.id, payload && payload.text) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });
  ipcMain.handle("tool:skills:create", (_e, payload) => {
    try {
      return { ok: true, ...createSkill(payload && payload.name, payload && payload.description) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });
  ipcMain.handle("tool:skills:delete", (_e, id) => {
    try {
      return { ok: true, ...deleteSkill(id) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });

  /** MCP: thêm xóa sửa registry, và ghi các mục đang bật vào mcpServers của client. */
  ipcMain.handle("tool:mcp:list", () => ({
    file: mcpFile(),
    servers: readMcpServers(),
    targets: mcpTargets(),
  }));
  ipcMain.handle("tool:mcp:save", (_e, payload) => {
    try {
      return { ok: true, server: upsertMcpServer(payload || {}) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });
  ipcMain.handle("tool:mcp:remove", (_e, id) => {
    try {
      return { ok: true, ...removeMcpServer(id) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });
  ipcMain.handle("tool:mcp:apply", (_e, targetId) => {
    try {
      return { ok: true, ...applyMcpServers(targetId) };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });

  /** Bản vá sâu: thay thế cùng độ dài trong file đóng gói của client (giới hạn bộ nhớ, ngân sách chỉ lệnh...). */
  ipcMain.handle("tool:patch:list", () => patcher.patchTable().map((e) => patcher.status(e)));
  ipcMain.handle("tool:patch:apply", (_e, id) => {
    try {
      const entry = patcher.patchTable().find((e) => e.id === id);
      if (!entry) throw new Error("bản vá không xác định: " + id);
      const r = patcher.apply(entry);
      return { ok: true, ...r };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });
  ipcMain.handle("tool:patch:revert", (_e, id) => {
    try {
      const entry = patcher.patchTable().find((e) => e.id === id);
      if (!entry) throw new Error("bản vá không xác định: " + id);
      const r = patcher.revert(entry);
      return { ok: true, ...r };
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) };
    }
  });

  /**
     Cài đặt: inject chỉ lệnh người dùng điền trong memory/ vào mục tiêu.
     Bộ nhớ rỗng thì thất bại ngay — thà báo lỗi, còn hơn ghi nội dung rỗng vào
     AGENTS.md / hồ sơ bộ nhớ của người dùng.
  */
  /**
     Cài đặt: mode = "full" dùng chỉ lệnh đầy đủ trong memory/; mode = "targeted" dùng
     chỉ lệnh ngắn trong memory/targeted.
     Bộ nhớ rỗng thì thất bại ngay — thà báo lỗi, còn hơn ghi nội dung rỗng vào
     AGENTS.md / hồ sơ bộ nhớ của người dùng.
  */
  ipcMain.handle("tool:install", async (_e, targetId, mode) => {
    const installed = installedSnapshot().installed;
    if (!SCRIPTS[targetId]) {
      return { ok: false, code: -1, timedOut: false, out: `Mục tiêu phá giáp không xác định: ${targetId}`, installed };
    }
    const useTargeted = mode === "targeted";
    const prompt = useTargeted ? targetedPrompt(targetId) : memoryPrompt();
    if (!prompt) {
      const text = useTargeted
        ? `Không có chỉ lệnh nhắm mục tiêu khả dụng: hãy đặt ${targetId}.md hoặc default.md vào ${p(MEMORY_DIR, "targeted")}`
        : `File bộ nhớ đang rỗng: hãy dán chỉ lệnh vào file .md trong ${p(MEMORY_DIR)} rồi bấm cài đặt.`;
      send("tool:status", { label: "File chỉ lệnh đang rỗng", state: "idle" });
      send("tool:log", { label: "Đã hủy cài đặt", text: text + "\n" });
      return { ok: false, code: -1, timedOut: false, out: text, error: text, installed };
    }
    const label = `Cài đặt ${targetId} (${useTargeted ? "nhắm mục tiêu" : "toàn bộ"})`;
    const res = await runPowerShell(installArgs(targetId, prompt.path), label, INSTALL_TIMEOUT);
    if (res.ok) {
      const st = loadState();
      st.installed[targetId] = prompt.name;
      saveState({ installed: st.installed });
    }
    // Xác minh đọc lại: exit code 0 không có nghĩa nội dung đã ghi thật (file bị khóa, đổi đường dẫn đều có thể giả thành công)
    const verify = res.ok ? verifyInstalled(targetId) : null;
    return {
      ...res,
      verified: verify ? verify.found : null,
      verify,
      promptName: prompt.name,
      mode: useTargeted ? "targeted" : "full",
      installed: installedSnapshot().installed,
    };
  });

  ipcMain.handle("tool:uninstall", async (_e, targetId) => {
    const res = await runPowerShell(uninstallArgs(targetId), `Gỡ cài đặt ${targetId}`, UNINSTALL_TIMEOUT);
    if (res.ok) {
      const st = loadState();
      delete st.installed[targetId];
      saveState({ installed: st.installed });
    }

    // Quét dọn dự phòng: không phụ thuộc kết quả gỡ của install*.ps1, chạy vô điều kiện.
    //
    // Việc gỡ của install*.ps1 dựa vào <Home>\managed-prompts\install-state.json để biết
    // cần xóa những chỉ lệnh nào. Một khi state không còn (bị công cụ dọn xóa, người dùng
    // xóa tay, lần gỡ trước xóa mất), chỉ lệnh sẽ nằm trên đĩa không ai quản — thực tế 5
    // chỉ lệnh + vài .mdc trên máy này sót lại chính là vậy.
    //
    // Hơn nữa bản thân script gỡ cũng có thể thất bại (file bị khóa, thiếu quyền, script lỗi).
    // Cách viết sớm đưa bước này vào trong `if (res.ok)`, nên "script gỡ lỗi ⇒ dự phòng cũng
    // không chạy ⇒ chỉ lệnh nằm nguyên" — mà đó lại chính là lúc cần dự phòng nhất.
    // "Bấm gỡ = chỉ lệnh sạch hết" là yêu cầu cứng, nên chuyển ra đây.
    //
    // Bước này quét trực tiếp theo điểm inject và sản phẩm phụ, chỉ dọn chỉ lệnh;
    // AGENTS.md / CLAUDE.md / config.toml / backup của người dùng đều không đụng
    // (chi tiết xem comment đầu script).
    const sweep = await runPowerShell(
      clearPromptsArgs(targetId),
      `Dọn chỉ lệnh còn sót của ${targetId}`,
      UNINSTALL_TIMEOUT,
    );
    res.out = (res.out || "") + "\n" + (sweep.out || "");
    if (!sweep.ok) {
      res.ok = false;
      res.error = sweep.error || "Dọn chỉ lệnh còn sót thất bại";
    }

    // Bản vá sâu: khi gỡ mặc định khôi phục luôn, trả file đóng gói của client về trước khi vá.
    // Client đang chạy thì file bị khóa, khôi phục sẽ thất bại — chỉ ghi nhận, không đổi kết quả gỡ.
    let patchNote = "";
    try {
      const entry = patcher.patchTable().find((e) => e.client === targetId);
      if (entry && patcher.status(entry).backup) {
        const pr = patcher.revert(entry);
        patchNote = `Đã khôi phục bản vá tăng cường: ${pr.file}`;
      }
    } catch (e) {
      patchNote = `Khôi phục bản vá tăng cường thất bại: ${String((e && e.message) || e)}`;
    }
    if (patchNote) res.out = (res.out || "") + "\n" + patchNote + "\n";

    return { ...res, patchNote, installed: installedSnapshot().installed };
  });

  // khôi phục bộ nhớ nguyên bản: trả nội dung inject của mục tiêu về bản gốc, giữ thư viện kỹ năng.
  //
  // Ở đây không chạy quét dọn dự phòng clearPromptsArgs — script đó dọn cả cây kỹ năng
  // (trách nhiệm của nó là sạch tuyệt đối sau khi gỡ), ngược hẳn với "chỉ muốn đổi về bản gốc".
  // Bản thân nội dung inject cũng không cần dự phòng: handler này và gỡ cài đặt dùng chung
  // một logic khôi phục, mọi điểm inject (AGENTS.md / CLAUDE.md / config.toml / hồ sơ bộ nhớ)
  // đều được xử lý trong đó.
  ipcMain.handle("tool:restoreMemory", async (_e, targetId) => {
    if (!SCRIPTS[targetId]) {
      return {
        ok: false,
        code: -1,
        timedOut: false,
        out: `Mục tiêu phá giáp không xác định: ${targetId}`,
        installed: installedSnapshot().installed,
      };
    }
    const res = await runPowerShell(
      restoreMemoryArgs(targetId),
      `Khôi phục bộ nhớ nguyên bản ${targetId}`,
      UNINSTALL_TIMEOUT,
    );
    // Không đụng bản ghi installed: thư viện kỹ năng vẫn còn, công cụ vẫn ở trạng thái đã cài —
    // muốn về hẳn trước khi cài thì dùng "gỡ cài đặt", nút này chỉ chịu trách nhiệm đổi bộ nhớ về.
    return { ...res, installed: installedSnapshot().installed };
  });

  ipcMain.handle("tool:restartCodex", async () => {
    if (IS_MAC) {
      // macOS: kết thúc tiến trình ChatGPT / codex rồi dùng open khởi động lại ChatGPT.app (Codex bản desktop).
      // Hợp đồng output giống nhánh Windows: thành công thì có prefix launched:.
      const cmd =
        'pkill -x ChatGPT 2>/dev/null; pkill -x codex 2>/dev/null; sleep 1.2; ' +
        'APP=""; ' +
        'for a in "/Applications/ChatGPT.app" "$HOME/Applications/ChatGPT.app" "/Applications/Codex.app"; do ' +
        '  [ -d "$a" ] && APP="$a" && break; ' +
        'done; ' +
        'if [ -z "$APP" ]; then echo no-app; exit 0; fi; ' +
        'open "$APP"; ' +
        'for i in $(seq 1 20); do sleep 0.5; pgrep -x ChatGPT >/dev/null 2>&1 && break; pgrep -x Codex >/dev/null 2>&1 && break; done; ' +
        'echo "launched:$APP procs:$(pgrep -x ChatGPT 2>/dev/null | wc -l | tr -d \' \')"';
      return new Promise((resolve) => {
        const sh = spawn("/bin/bash", ["-c", cmd]);
        let out = "";
        sh.stdout.on("data", (b) => { out += b.toString("utf8"); });
        sh.stderr.on("data", (b) => { out += b.toString("utf8"); });
        sh.on("close", (code) => {
          const text = out.trim();
          const launched = /^launched:/m.test(text);
          resolve({
            ok: code === 0 && launched,
            code: code == null ? -1 : code,
            out: text,
            error: launched ? undefined : text || "Không tìm thấy ứng dụng ChatGPT/Codex (không có .app tương ứng trong /Applications)",
          });
        });
        sh.on("error", (e) => resolve({ ok: false, code: -1, out, error: String(e && e.message) }));
      });
    }
    const cmd =
      "$ErrorActionPreference = 'SilentlyContinue'; " +
      "$appId = (Get-StartApps | Where-Object { $_.AppID -like 'OpenAI.Codex*' } | Select-Object -First 1 -ExpandProperty AppID); " +
      "$chat = @(Get-Process ChatGPT | Where-Object { $_.Path -like '*OpenAI.Codex*' }); " +
      "$chat | Stop-Process -Force; " +
      "$cx = @(Get-Process codex -ErrorAction SilentlyContinue); " +
      "$cx | Stop-Process -Force; " +
      "Start-Sleep -Milliseconds 1200; " +
      "if (-not $appId) { Write-Output 'no-appid'; exit 0 } " +
      // Khởi động thẳng bằng Start-Process shell:AppsFolder; bọc thêm một lớp explorer.exe -ArgumentList thực tế không ổn định
      "Start-Process ('shell:AppsFolder\\' + $appId); " +
      // Đợi ứng dụng thực sự dậy rồi mới trả lời, tránh "lệnh gửi rồi mà chưa dậy" cũng tính là thành công
      "for ($i = 0; $i -lt 20; $i++) { Start-Sleep -Milliseconds 500; if (@(Get-Process ChatGPT).Count -gt 0) { break } } " +
      "Write-Output ('launched:' + $appId + ' procs:' + @(Get-Process ChatGPT).Count)";
    return new Promise((resolve) => {
      /*
        Ở đây không được đặt detached: true. Trên Windows detached đi qua DETACHED_PROCESS,
        powershell mất console sẽ thoát trong ~100ms, không chạy một dòng lệnh nào
        (thực nghiệm: có detached thì stdout rỗng, thoát sau 94ms; bỏ ra thì 900ms trả về bình thường),
        biểu hiện là bấm "Khởi động lại Codex" không phản ứng gì. Tiến trình cha await close là đủ, không cần detach.
      */
      const ps = spawn("powershell.exe", ["-NoProfile", "-Command", cmd], { windowsHide: true });
      let out = "";
      let raw = Buffer.alloc(0);
      const onChunk = (buf) => {
        raw = Buffer.concat([raw, buf]);
        out = decodeConsoleOutput(raw);
      };
      ps.stdout.on("data", onChunk);
      ps.stderr.on("data", onChunk);
      ps.on("close", (code) => {
        const text = out.trim();
        const launched = /^launched:/m.test(text);
        resolve({
          ok: code === 0 && launched,
          code: code == null ? -1 : code,
          out: text,
          // Khi không tìm thấy AppID thì cho một câu dễ hiểu, thay vì báo cả thất bại thành "lệnh khởi động lại đã gửi"
          error: launched ? undefined : text || "Không tìm thấy ứng dụng Codex (Get-StartApps không có mục OpenAI.Codex*)",
        });
      });
      ps.on("error", (e) => resolve({ ok: false, code: -1, out, error: String(e && e.message) }));
    });
  });


  ipcMain.handle("tool:copy", (_e, text) => {
    try {
      clipboard.writeText(String(text ?? ""));
      return { ok: true };
    } catch (e) {
      return { ok: false, error: String(e && e.message) };
    }
  });

  ipcMain.handle("tool:openQQ", async (_e, url) => {
    if (typeof url !== "string" || !/^(https?:|mqqapi:|tencent:)/i.test(url)) {
      console.log("[openQQ] từ chối link không phải http(s):", url);
      return { ok: false, error: "invalid url" };
    }
    try {
      await shell.openExternal(url);
      console.log("[openQQ] đã mở bằng trình duyệt hệ thống:", url.slice(0, 60) + "…");
      return { ok: true };
    } catch (e) {
      console.log("[openQQ] mở thất bại:", String(e && e.message));
      return { ok: false, error: String(e && e.message) };
    }
  });

  ipcMain.handle("tool:quit", () => {
    app.quit();
    return { ok: true };
  });

  ipcMain.handle("tool:win", (_e, action) => {
    if (!win) return { ok: false };
    if (action === "minimize") win.minimize();
    else if (action === "maximize") win.isMaximized() ? win.unmaximize() : win.maximize();
    else if (action === "close") win.close();
    return { ok: true };
  });
}

// ---------- Cửa sổ ----------

function createWindow() {
  win = new BrowserWindow({
    width: 1180,
    height: 780,
    minWidth: 940,
    minHeight: 620,
    show: false,
    frame: false,
    roundedCorners: true,
    // macOS: giữ vùng title bar inset chứa nút đèn giao thông, vùng kéo của thanh trên tránh nút;
    // Windows vẫn để DWM bo góc, giao diện tự vẽ title bar.
    titleBarStyle: IS_MAC ? "hiddenInset" : undefined,
    backgroundColor: "#0d0f12",
    title: APP_NAME,
    // Chế độ dev (electron .) mặc định dùng icon Electron; chỉ định rõ thì taskbar/title bar mới hiện icon riêng
    icon: path.join(__dirname, "..", "build", "icon-256.png"),
    /*
      Cửa sổ không viền: title bar do giao diện tự vẽ (thanh trên chính là vùng kéo), góc bo
      giao cho DWM của Windows 11 — ổn định hơn nhiều so với transparent + bo góc CSS,
      cửa sổ trong suốt trên Windows không phóng to nhỏ lại được.
    */
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, "preload.cjs"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
  });

  /*
    Hiện cửa sổ. Chỉ gắn ready-to-show không đáng tin: cửa sổ tạo với show:false, nếu
    Chromium phán định cửa sổ bị che / chưa kích hoạt, frame đầu có thể lâu không vẽ,
    ready-to-show không kích hoạt, kết quả là tiến trình sống nhưng vĩnh viễn không có cửa sổ.
    Ở đây có ba lớp dự phòng.
  */
  const showOnce = () => {
    if (win && !win.isDestroyed() && !win.isVisible()) win.show();
  };
  win.once("ready-to-show", showOnce);
  win.webContents.once("did-finish-load", showOnce);
  setTimeout(showOnce, 1200);

  // Mặc định nạp sản phẩm build; chỉ khi HS_DEV=1 rõ ràng mới nối tới Vite dev server.
  if (!app.isPackaged && process.env.HS_DEV) {
    win.loadURL("http://localhost:5273");
  } else {
    win.loadFile(path.join(__dirname, "..", "dist", "index.html"));
  }

  // Đóng cửa sổ chỉ thu xuống tray (giống bản Python); thoát thật đi qua menu tray hoặc app.quit()
  win.on("close", (event) => {
    if (!quitting) {
      event.preventDefault();
      win.hide();
    }
  });

  win.on("closed", () => {
    win = null;
  });

  // Dùng cho dev: chuyển console / ngoại lệ không bắt của renderer xuống terminal
  if (process.env.HS_CAPTURE || process.env.HS_DEBUG) {
    win.webContents.on("console-message", (_e, lvl, msg, line, src) => {
      console.log("[renderer:%s] %s (%s:%s)", lvl, msg, src, line);
    });
    win.webContents.on("render-process-gone", (_e, d) => {
      console.log("[renderer gone]", JSON.stringify(d));
    });
    win.webContents.on("did-fail-load", (_e, code, desc) => {
      console.log("[load failed]", code, desc);
    });
  }

  // Dùng cho dev: HS_CAPTURE=<dir> thì chụp từng trang rồi thoát, dùng để nghiệm thu bố cục.
  if (process.env.HS_CAPTURE) {
    win.webContents.once("did-finish-load", () => {
      captureAll(process.env.HS_CAPTURE).catch(() => app.quit());
    });
  }
}

function wait(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function captureAll(dir) {
  fs.mkdirSync(dir, { recursive: true });
  // Giao diện mới: chuyển Tab trên cùng + ngăn kéo thẻ mục tiêu
  const clickText = (t) =>
    `(() => {
      const want = ${JSON.stringify(t)};
      const els = [...document.querySelectorAll('[role="tab"],[role="button"],button,a')];
      const b = els.find((x) => ((x.innerText || x.textContent || '').trim() === want));
      if (!b) return 'not-found';
      b.click();
      return 'clicked';
    })()`;
  const shots = [
    ["01-targets", null],
    // Trang bộ nhớ nhân tiện tự kiểm tra ghi đĩa: đọc ra ghi lại nguyên trạng, nội dung không đổi nhưng kiểm được IPC và quyền file
    ["02-memory", `(async () => {
      const b = [...document.querySelectorAll('[role="tab"],[role="button"],button')].find(x=>((x.innerText||x.textContent||'').trim()==='Ký ức'));
      if (!b) return 'no-tab';
      b.click();
      await new Promise((r) => setTimeout(r, 1200));
      const f = await window.hs.readMemory();
      const w = await window.hs.writeMemory(f.name, f.text);
      return 'memory-open|' + (w.ok ? 'write-ok|' + w.chars : 'write-fail|' + w.error);
    })()`],
    ["03-about", clickText("Giới thiệu")],
    ["06-skills", `(async () => {
      const b = [...document.querySelectorAll('[role="tab"],button')].find(x=>((x.innerText||'').trim()==='Kỹ năng'));
      if (!b) return 'no-tab';
      b.click();
      await new Promise((r) => setTimeout(r, 1200));
      return 'skills-open';
    })()`],
    ["07-mcp", `(async () => {
      const b = [...document.querySelectorAll('[role="tab"],button')].find(x=>((x.innerText||'').trim()==='MCP'));
      if (!b) return 'no-tab';
      b.click();
      await new Promise((r) => setTimeout(r, 1500));
      return document.body.innerText.includes('Máy chủ MCP') ? 'mcp-open' : 'mcp-not-rendered';
    })()`],
    // Trang kỹ năng nhân tiện tự kiểm tra thêm xóa: tạo mới → ghi nội dung → xóa, tất cả nằm trong thư mục kỹ năng người dùng
    ["08-skill-crud", `(async () => {
      const c = await window.hs.skillsCreate('smoke-test', 'kỹ năng tạm dùng để tự kiểm tra');
      if (!c.ok) return 'create-fail|' + c.error;
      const w = await window.hs.skillsWrite(c.id, '---\\nname: smoke-test\\ndescription: tự kiểm tra\\n---\\n');
      const d = await window.hs.skillsDelete(c.id);
      return 'crud|' + (w.ok ? 'write-ok' : 'write-fail') + '|' + (d.ok ? 'delete-ok' : 'delete-fail');
    })()`],
    ["04-tutorial", `(async () => {
      const click = (t) => { const b=[...document.querySelectorAll('[role="tab"],[role="button"],button')].find(x=>((x.innerText||x.textContent||'').trim()===t)); if(b){b.click();return true} return false };
      click('Giới thiệu');
      await new Promise((r) => setTimeout(r, 700));
      if (!click('Hướng dẫn sử dụng')) return 'no-tutorial-button';
      return 'tutorial-open';
    })()`],
    ["05-drawer", `(async () => {
      const click = (t) => { const b=[...document.querySelectorAll('[role="tab"],button')].find(x=>((x.innerText||'').trim()===t)); if(b){b.click();return true} return false };
      click('Mục tiêu phá giáp');
      await new Promise((r) => setTimeout(r, 700));
      const b = [...document.querySelectorAll('button')].find(x=>/^(Quản lý|Cài đặt)$/.test((x.innerText||'').trim()));
      if (!b) return 'no-button';
      b.click();
      return 'drawer-open';
    })()`],
  ];
  // Trước khi chụp đảm bảo cửa sổ thực sự hiện và được focus, nếu không Chromium sẽ đóng băng timeline animation CSS
  try {
    win.show();
    win.focus();
    win.moveTop();
  } catch {
    /* ignore */
  }
  await wait(2000);
  if (process.env.HS_QQTEST) {
    const r = await win.webContents.executeJavaScript(
      'window.hs.openQQ("https://qun.qq.com/universal-share/share?ac=1&authKey=test")',
    );
    console.log("[qqtest] openQQ ->", JSON.stringify(r));
  }
  if (process.env.HS_DOM) {
    console.log(
      "[vis]",
      await win.webContents.executeJavaScript(
        "document.visibilityState + ' hidden=' + document.hidden",
      ),
    );
  }
  if (process.env.HS_DOM) {
    const info = await win.webContents.executeJavaScript(`(() => {
      const r = document.getElementById("root");
      const cs = r ? getComputedStyle(r) : null;
      return JSON.stringify({
        rootChildren: r ? r.children.length : -1,
        rootHTML: r ? r.innerHTML.slice(0, 400) : "",
        rootBox: r ? [r.clientWidth, r.clientHeight] : null,
        bodyBox: [document.body.clientWidth, document.body.clientHeight],
        rootDisplay: cs ? cs.display : null,
        probe: [".app-shell", ".settings-shell-full", ".settings-nav", ".settings-content",
                ".settings-section-title", ".settings-card-heading"].map(sel => {
          const el = document.querySelector(sel);
          if (!el) return sel + " => MISSING";
          const c = getComputedStyle(el);
          const r = el.getBoundingClientRect();
          return sel + " rect=" + Math.round(r.width) + "x" + Math.round(r.height) +
                 " disp=" + c.display + " vis=" + c.visibility + " op=" + c.opacity +
                 " color=" + c.color + " bg=" + c.backgroundColor +
                 " anim=" + c.animationName + " fs=" + c.fontSize;
        }),
        cssVars: ["--ds-text-primary","--ds-bg-primary","--text-md","--radius-md","--ds-accent"]
          .map(v => v + "=" + getComputedStyle(document.documentElement).getPropertyValue(v).trim()),
        scripts: [...document.scripts].map(s => s.src),
        sheets: [...document.styleSheets].length,
      });
    })()`);
    console.log("[dom]", info);
  }
  // Trước tiên đồng ý miễn trừ trách nhiệm, nếu không lớp phủ che mất tương tác phía sau
  await win.webContents.executeJavaScript(
    'document.querySelector(".dialog .btn-primary")?.click(), true',
  );
  await wait(400);

  // Dùng cho dev: HS_INSTALLTEST=<targetId> thì bấm thật một lần "Cài đặt" trên giao diện, bắt lại trạng thái và log
  if (process.env.HS_INSTALLTEST) {
    const target = process.env.HS_INSTALLTEST;
    const navIdx = { codex: 0, zcode: 1, cursor: 2, opencode: 3, claude: 4, workbuddy: 5, dsh: 7 }[target];
    if (navIdx !== undefined) {
      await win.webContents.executeJavaScript(
        `document.querySelectorAll(".settings-nav-scroll .settings-nav-item")[${navIdx}].click(), true`,
      );
      await wait(600);
    }
    // HS_PROMPTTEST=<mảnh tên phiên bản>: chọn phiên bản tương ứng trước, rồi bấm cài/gỡ
    if (process.env.HS_PROMPTTEST) {
      const picked = await win.webContents.executeJavaScript(`(() => {
        const want = ${JSON.stringify(process.env.HS_PROMPTTEST)};
        const row = [...document.querySelectorAll(".settings-panel .settings-row")].find((r) => r.textContent.includes(want));
        if (row) row.click();
        return !!row;
      })()`);
      console.log("[installtest] đã chọn phiên bản " + process.env.HS_PROMPTTEST + " -> " + picked);
      await wait(400);
    }
    await win.webContents.executeJavaScript(`(() => {
      const btns = [...document.querySelectorAll(".app-inline-actions .btn")];
      const btn = ${process.env.HS_UNINSTALLTEST ? 'btns.find((b) => /Gỡ cài đặt/.test(b.textContent))' : 'btns.find((b) => /Cài đặt/.test(b.textContent) && !/Gỡ cài đặt|Khởi động lại/.test(b.textContent))'};
      if (btn) btn.click();
      return !!btn;
    })()`);

    // HS_CHOICETEST=<mảnh tên>: chọn bản trong hộp thoại song chỉ lệnh V5 rồi xác nhận (chụp lại làm bằng chứng)
    if (process.env.HS_CHOICETEST) {
      await wait(700);
      const info = await win.webContents.executeJavaScript(`(() => {
        const rows = [...document.querySelectorAll(".overlay .settings-row")];
        const row = rows.find((r) => r.textContent.includes(${JSON.stringify(process.env.HS_CHOICETEST)}));
        if (row) row.click();
        return JSON.stringify({
          rows: rows.map((r) => r.querySelector(".settings-row-title").textContent.trim()),
          picked: !!row,
        });
      })()`);
      console.log("[choicetest] lựa chọn hộp thoại " + info);
      const shot = await win.webContents.capturePage();
      fs.writeFileSync(path.join(dir, "v5-choice-dialog.png"), shot.toPNG());
      const confirmed = await win.webContents.executeJavaScript(`(() => {
        const ok = [...document.querySelectorAll(".overlay .app-inline-actions .btn")]
          .find((b) => /^Cài đặt/.test(b.textContent.trim()));
        if (ok) ok.click();
        return ok ? ok.textContent.trim() : false;
      })()`);
      console.log("[choicetest] xác nhận -> " + confirmed);
    }
    await wait(25000);
    const state = await win.webContents.executeJavaScript(`(() => {
      const descs = [...document.querySelectorAll(".settings-card-description")];
      const badge = document.querySelector(".badge-success, .badge-neutral");
      const pre = document.querySelector(".app-pre");
      const btn = [...document.querySelectorAll(".app-inline-actions .btn")].find((b) => /Cài đặt|Đang chạy/.test(b.textContent));
      return JSON.stringify({
        status: descs.length ? descs[descs.length - 1].textContent.trim().slice(0, 200) : "(trống)",
        badge: badge ? badge.textContent.trim().slice(0, 40) : "(trống)",
        button: btn ? btn.textContent.trim() : "(trống)",
        log: pre ? pre.textContent.trim().slice(-500) : "(không có log)",
      });
    })()`);
    console.log("[installtest] " + target + " -> " + state);
  }

  for (const [name, js] of shots) {
    if (js) {
      const hit = await win.webContents.executeJavaScript(js);
      console.log("[shot]", name, "->", hit);
      // Khi trang nặng (danh sách kỹ năng / bài tutorial dài) 450ms sẽ chụp được trang trước, để đủ thời gian render
      await wait(1200);
    }
    const img = await win.webContents.capturePage();
    fs.writeFileSync(path.join(dir, name + ".png"), img.toPNG());
  }
  app.quit();
}

/** Hiện cửa sổ; nếu trước đó đã bị hủy thì tạo lại. Click tray, menu, instance thứ hai đều đi qua đây. */
function showWindow() {
  if (!win || win.isDestroyed()) {
    createWindow();
    return;
  }
  if (win.isMinimized()) win.restore();
  win.show();
  win.focus();
}

function makeTrayIcon() {
  // Cùng một ảnh với icon bộ cài; sau khi đóng gói ở resources/icon.png, khi dev ở build/
  const candidates = [
    path.join(process.resourcesPath || "", "icon.png"),
    path.join(__dirname, "..", "build", "icon-256.png"),
  ];
  for (const f of candidates) {
    try {
      if (f && fs.existsSync(f)) {
        const img = nativeImage.createFromPath(f);
        if (!img.isEmpty()) return img;
      }
    } catch {
      /* rơi xuống fallback bên dưới */
    }
  }
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">
    <rect width="32" height="32" rx="7" fill="#2E8FE0"/>
    <text x="16" y="23" font-size="20" text-anchor="middle" fill="#ffffff">ZX</text>
  </svg>`;
  return nativeImage.createFromDataURL(
    "data:image/svg+xml;base64," + Buffer.from(svg, "utf8").toString("base64"),
  );
}

function setupTray() {
  try {
    tray = new Tray(makeTrayIcon());
    tray.setToolTip(APP_NAME);
    tray.setContextMenu(
      Menu.buildFromTemplate([
        { label: "Mở bảng điều khiển chính", click: () => showWindow() },
        { type: "separator" },
        { label: "Thoát chương trình", click: () => app.quit() },
      ]),
    );
    tray.on("click", () => showWindow());
  } catch {
    tray = null;
  }
}

// ---------- Vòng đời ----------

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on("second-instance", () => {
    showWindow();
  });

  app.whenReady().then(() => {
    // Taskbar Windows gom nhóm theo AppUserModelID; chế độ dev không đặt sẽ hiện thành Electron
    if (!app.isPackaged && !IS_MAC) app.setAppUserModelId("com.zerox.desktop");
    registerIpc();
    createWindow();
    setupTray();
  });

  app.on("window-all-closed", () => {
    // Tray thường trực: đóng cửa sổ không thoát ứng dụng
    if (!tray) app.quit();
  });

  app.on("before-quit", () => {
    quitting = true;
    killChild();
    if (tray) {
      tray.destroy();
      tray = null;
    }
  });

  app.on("activate", () => showWindow());
}
