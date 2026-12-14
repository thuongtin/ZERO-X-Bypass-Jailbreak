/** Wrapper kiểu của các IPC interface mà preload expose. */

export type InstalledMap = Record<string, string | boolean>;

export type InstallResult = {
  ok: boolean;
  code: number;
  out: string;
  timedOut: boolean;
  installed: InstalledMap;
  error?: string;
  /** Kết quả xác minh đọc ngược: true=tìm thấy nội dung đã tiêm trong file đích; false=không thấy; null=target này không xác minh được */
  verified?: boolean | null;
  verify?: { checked: boolean; found: boolean | null; files?: string[]; note?: string };
  /** File chỉ lệnh thực sự dùng cho lần tiêm này (toàn bộ hoặc có mục tiêu). */
  promptName?: string;
  /** Khi gỡ cài đặt có khôi phục patch tăng cường không (kèm giải thích). */
  patchNote?: string;
  mode?: "full" | "targeted";
};

export type InjectMode = "full" | "targeted";

/** Khởi động lại Codex: out là output nguyên bản của PowerShell, khi lỗi thì error kèm lý do đọc được. */
export type RestartResult = { ok: boolean; code?: number; out?: string; error?: string };

/** File chỉ lệnh đang dùng dưới memory/; null = người dùng chưa điền nội dung. */
export type MemoryPrompt = { path: string; name: string; chars: number } | null;

/** Nội dung file chỉ lệnh sửa ở trang "Bộ nhớ". exists=false nghĩa là chưa ghi xuống đĩa. */
export type MemoryFile = { name: string; path: string; text: string; exists: boolean };

/** Kết quả lưu nội dung chỉ lệnh. */
export type MemorySaveResult = { ok: boolean; name?: string; chars?: number; error?: string };

/** Một SKILL.md trong kho kỹ năng. desc lấy 240 ký tự đầu của description ở header. */
export type SkillItem = { id: string; name: string; desc: string; chars: number };

/** Tình trạng đồng bộ thư mục skills của một client. */
export type SkillTargetState = { dir: string; count: number };

export type SkillList = {
  root: string;
  items: SkillItem[];
  targets: Record<string, SkillTargetState>;
};

export type SkillFile = { ok: boolean; id?: string; path?: string; text?: string; error?: string };
export type SkillSaveResult = { ok: boolean; id?: string; chars?: number; error?: string };
export type SkillCreateResult = { ok: boolean; id?: string; path?: string; error?: string };

/** Một mục trong registry MCP. args/env ghi nguyên văn vào config của client. */
export type McpServer = {
  id: string;
  name: string;
  command: string;
  args: string[];
  env: Record<string, string>;
  enabled: boolean;
};

export type McpList = {
  file: string;
  servers: McpServer[];
  targets: Record<string, string>;
};

export type McpApplyResult = {
  ok: boolean;
  target?: string;
  path?: string;
  count?: number;
  error?: string;
};

/** Mục patch sâu: thay thế cùng độ dài trong file đã đóng gói của client. */
export type PatchState = "applied" | "pending" | "skipped" | "missing";

export type PatchItem = {
  id: string;
  client: string;
  label: string;
  detail: string;
  state: PatchState;
  file?: string | null;
  fromTotal?: number;
  toTotal?: number;
  backup?: boolean;
  /** Process client có đang chạy không (đang chạy thì không ghi được asar của nó). */
  running?: boolean;
  error?: string;
  anchors: { from: string; to: string }[];
};

export type PatchActionResult = {
  ok: boolean;
  file?: string;
  changed?: number;
  backup?: string;
  restoredFrom?: string;
  size?: number;
  error?: string;
};

export type AppState = {
  installed: InstalledMap;
  version: string;
};

export type LogPayload = { label: string; text: string };
export type StatusPayload = { label: string; state: "running" | "idle" };
export type NotifyPayload = { level: "info" | "warn"; text: string };

export type HsApi = {
  state(): Promise<AppState>;
  memory(): Promise<MemoryPrompt>;
  readMemory(): Promise<MemoryFile>;
  writeMemory(name: string, text: string): Promise<MemorySaveResult>;
  skillsList(): Promise<SkillList>;
  skillsRead(id: string): Promise<SkillFile>;
  skillsWrite(id: string, text: string): Promise<SkillSaveResult>;
  skillsCreate(name: string, description: string): Promise<SkillCreateResult>;
  skillsDelete(id: string): Promise<{ ok: boolean; id?: string; error?: string }>;
  mcpList(): Promise<McpList>;
  mcpSave(server: Partial<McpServer>): Promise<{ ok: boolean; server?: McpServer; error?: string }>;
  mcpRemove(id: string): Promise<{ ok: boolean; id?: string; error?: string }>;
  mcpApply(targetId: string): Promise<McpApplyResult>;
  patchList(): Promise<PatchItem[]>;
  patchApply(id: string): Promise<PatchActionResult>;
  patchRevert(id: string): Promise<PatchActionResult>;
  install(targetId: string, mode?: InjectMode): Promise<InstallResult>;
  uninstall(targetId: string): Promise<InstallResult>;
  /** Cài lại bộ nhớ gốc (chỉ WorkBuddy): khôi phục hồ sơ bộ nhớ trước khi cài, giữ lại kho kỹ năng. */
  restoreMemory(targetId: string): Promise<InstallResult>;
  restartCodex(): Promise<RestartResult>;
  openQQ(url: string): Promise<{ ok: boolean }>;
  copy(text: string): Promise<{ ok: boolean }>;
  quit(): Promise<{ ok: boolean }>;
  win(action: "minimize" | "maximize" | "close"): Promise<{ ok: boolean }>;
  onLog(cb: (p: LogPayload) => void): () => void;
  onStatus(cb: (p: StatusPayload) => void): () => void;
  onNotify(cb: (p: NotifyPayload) => void): () => void;
};

declare global {
  interface Window {
    hs: HsApi;
  }
}

export const hs: HsApi = window.hs;
