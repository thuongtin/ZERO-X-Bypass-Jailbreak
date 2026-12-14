/**
 * ZERO-X ArmorBreak · Giao diện
 *
 * Bố cục: điều hướng trên cùng + lưới thẻ mục tiêu + ngăn kéo bên phải,
 * component và màu sắc lấy từ Astryx dark theme. Chức năng vẫn đi qua window.hs do preload expose.
 */
import { useCallback, useEffect, useMemo, useState } from "react";

import "@astryxdesign/core/reset.css";
import "@astryxdesign/core/astryx.css";
import "@astryxdesign/theme-neutral/theme.css";
import { Theme } from "@astryxdesign/core/theme";
import { neutralTheme } from "@astryxdesign/theme-neutral/built";
import { Button } from "@astryxdesign/core/Button";
import { Badge } from "@astryxdesign/core/Badge";
import { TabList, Tab } from "@astryxdesign/core/TabList";
import { Drawer } from "@astryxdesign/core/Drawer";
import { StatusDot } from "@astryxdesign/core/StatusDot";

import {
  APP_NAME,
  APP_VERSION,
  TARGETS,
  DISCLAIMER_TEXT,
  DISCLAIMER_TITLE,
  TUTORIAL_TEXT,
  TUTORIAL_TITLE,
  QQ_GROUP,
  QQ_LINK,
  RELAY_LINK,
} from "./data/targets";
import {
  hs,
  type InstalledMap,
  type MemoryPrompt,
  type SkillItem,
  type SkillTargetState,
  type McpServer,
  type InjectMode,
  type PatchItem,
} from "./lib/hs";
import "./ui.css";
import logo from "./assets/logo.png";

type Section = "targets" | "memory" | "skills" | "mcp" | "about";
type Tone = "idle" | "busy" | "ok" | "err";

const STATUS_DOT: Record<Tone, "neutral" | "accent" | "success" | "error"> = {
  idle: "neutral",
  busy: "accent",
  ok: "success",
  err: "error",
};

const PATCH_LABEL: Record<string, string> = {
  applied: "Đã áp dụng",
  pending: "Chưa áp dụng",
  skipped: "Neo không khớp",
  missing: "Không thấy tệp",
};

export function App() {
  const [section, setSection] = useState<Section>("targets");
  const [openTarget, setOpenTarget] = useState<string | null>(null);
  const [installed, setInstalled] = useState<InstalledMap>({});
  const [memory, setMemory] = useState<MemoryPrompt>(null);
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState("Sẵn sàng");
  const [level, setLevel] = useState<Tone>("idle");
  const [logText, setLogText] = useState("");
  const [logOpen, setLogOpen] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [tutorialOpen, setTutorialOpen] = useState(false);
  // Trang “Ký ức”: sửa nội dung chỉ lệnh trong thư mục memory
  const [memName, setMemName] = useState("lenh-tap.md");
  const [memText, setMemText] = useState("");
  const [memSaved, setMemSaved] = useState("");
  const [memBusy, setMemBusy] = useState(false);
  // Chế độ tiêm: full = chỉ lệnh đầy đủ trong memory; targeted = chỉ lệnh ngắn theo mục tiêu trong memory/targeted
  const [injectMode, setInjectMode] = useState<InjectMode>("full");
  // Trang “Kỹ năng”: xem và sửa thư viện kỹ năng đi kèm gói
  const [skillItems, setSkillItems] = useState<SkillItem[]>([]);
  const [skillTargets, setSkillTargets] = useState<Record<string, SkillTargetState>>({});
  const [skillId, setSkillId] = useState("");
  const [skillText, setSkillText] = useState("");
  const [skillSaved, setSkillSaved] = useState("");
  const [skillBusy, setSkillBusy] = useState(false);
  const [newSkillName, setNewSkillName] = useState("");
  const [newSkillDesc, setNewSkillDesc] = useState("");
  // Trang “MCP”: registry + một nút ghi vào client
  const [mcpServers, setMcpServers] = useState<McpServer[]>([]);
  const [mcpTargets, setMcpTargets] = useState<Record<string, string>>({});
  const [mcpFile, setMcpFile] = useState("");
  const [mcpId, setMcpId] = useState("");
  const [mcpName, setMcpName] = useState("");
  const [mcpCommand, setMcpCommand] = useState("");
  const [mcpArgs, setMcpArgs] = useState("");
  const [mcpEnv, setMcpEnv] = useState("");
  const [mcpBusy, setMcpBusy] = useState(false);
  // Trang “Sâu”: bản vá tệp đóng gói của client (thay thế cùng độ dài)
  const [patches, setPatches] = useState<PatchItem[]>([]);
  const [patchBusy, setPatchBusy] = useState(false);
  // Công tắc “Bản vá tăng cường” của từng mục tiêu, mặc định bật (chưa tắt tường minh là true)
  const [patchEnabled, setPatchEnabled] = useState<Record<string, boolean>>(() => {
    try {
      return JSON.parse(localStorage.getItem("zx.patchEnabled") || "{}");
    } catch {
      return {};
    }
  });

  useEffect(() => {
    document.title = APP_NAME;
  }, []);

  const refresh = useCallback(() => {
    void hs.state().then((s) => setInstalled(s.installed || {}));
    void hs.memory().then(setMemory);
  }, []);

  useEffect(refresh, [refresh]);

  const loadMemory = useCallback(async () => {
    const f = await hs.readMemory();
    setMemName(f.name);
    setMemText(f.text);
    setMemSaved(f.text);
  }, []);

  // Chỉ đọc đĩa khi vào trang ký ức: tự động làm mới sau khi cài không được ghi đè nội dung đang sửa
  useEffect(() => {
    if (section === "memory") void loadMemory();
  }, [section, loadMemory]);

  const memDirty = memText !== memSaved;

  // Trang “Kỹ năng”: vào trang thì đọc danh sách, bấm bên trái thì đọc một nội dung
  const loadSkillList = useCallback(async () => {
    const list = await hs.skillsList();
    setSkillItems(list.items);
    setSkillTargets(list.targets);
    const first = list.items[0];
    if (!first) return;
    const f = await hs.skillsRead(first.id);
    if (f.ok) {
      setSkillId(first.id);
      setSkillText(f.text || "");
      setSkillSaved(f.text || "");
    }
  }, []);

  const openSkill = useCallback(async (id: string) => {
    const f = await hs.skillsRead(id);
    if (!f.ok) {
      setToast("Đọc thất bại: " + (f.error || "tệp không tồn tại"));
      return;
    }
    setSkillId(id);
    setSkillText(f.text || "");
    setSkillSaved(f.text || "");
  }, []);

  useEffect(() => {
    if (section === "skills") void loadSkillList();
  }, [section, loadSkillList]);

  const skillDirty = skillText !== skillSaved;

  const saveSkill = async () => {
    setSkillBusy(true);
    try {
      const r = await hs.skillsWrite(skillId, skillText);
      if (r.ok) {
        setSkillSaved(skillText);
        setToast(`Đã lưu ${skillId} (${r.chars} ký tự)`);
        const list = await hs.skillsList();
        setSkillItems(list.items);
        setSkillTargets(list.targets);
      } else {
        setToast("Lưu thất bại: " + (r.error || "không ghi được tệp"));
      }
    } finally {
      setSkillBusy(false);
    }
  };

  /** Tạo kỹ năng mới: chỉ nhận tên và một câu mô tả, nội dung mở theo mẫu, sau đó sửa trực tiếp được. */
  const createSkill = async () => {
    const name = newSkillName.trim();
    if (!name) {
      setToast("Hãy điền tên kỹ năng trước");
      return;
    }
    const r = await hs.skillsCreate(name, newSkillDesc.trim());
    if (!r.ok || !r.id) {
      setToast("Tạo mới thất bại: " + (r.error || "lỗi không xác định"));
      return;
    }
    setNewSkillName("");
    setNewSkillDesc("");
    await loadSkillList();
    await openSkill(r.id);
    setToast(`Đã tạo kỹ năng ${r.id}`);
  };

  const removeSkill = async () => {
    if (!skillId) return;
    if (!window.confirm(`Xóa kỹ năng ${skillId}? Toàn bộ thư mục sẽ bị gỡ.`)) return;
    const r = await hs.skillsDelete(skillId);
    if (!r.ok) {
      setToast("Xóa thất bại: " + (r.error || "lỗi không xác định"));
      return;
    }
    setSkillId("");
    setSkillText("");
    setSkillSaved("");
    await loadSkillList();
    setToast(`Đã xóa ${r.id}`);
  };

  // Trang “MCP”
  const loadMcp = useCallback(async () => {
    const j = await hs.mcpList();
    setMcpServers(j.servers);
    setMcpTargets(j.targets);
    setMcpFile(j.file);
  }, []);

  useEffect(() => {
    if (section === "mcp") void loadMcp();
  }, [section, loadMcp]);

  const editMcp = (s: McpServer) => {
    setMcpId(s.id);
    setMcpName(s.name);
    setMcpCommand(s.command);
    setMcpArgs((s.args || []).join(" "));
    setMcpEnv(
      Object.entries(s.env || {})
        .map(([k, v]) => `${k}=${v}`)
        .join("\n"),
    );
  };

  const resetMcpForm = () => {
    setMcpId("");
    setMcpName("");
    setMcpCommand("");
    setMcpArgs("");
    setMcpEnv("");
  };

  /** Biến môi trường nhập theo “mỗi dòng một KEY=VALUE”, dòng trống bỏ qua. */
  const parseEnv = (text: string) => {
    const env: Record<string, string> = {};
    for (const line of text.split(/\r?\n/)) {
      const i = line.indexOf("=");
      if (i <= 0) continue;
      const k = line.slice(0, i).trim();
      const v = line.slice(i + 1).trim();
      if (k) env[k] = v;
    }
    return env;
  };

  const saveMcp = async () => {
    setMcpBusy(true);
    try {
      const r = await hs.mcpSave({
        id: mcpId || undefined,
        name: mcpName,
        command: mcpCommand,
        args: mcpArgs.split(/\s+/).filter(Boolean),
        env: parseEnv(mcpEnv),
        enabled: true,
      });
      if (!r.ok) {
        setToast("Lưu thất bại: " + (r.error || "lỗi không xác định"));
        return;
      }
      resetMcpForm();
      await loadMcp();
      setToast(`Đã lưu MCP: ${r.server?.name}`);
    } finally {
      setMcpBusy(false);
    }
  };

  const removeMcp = async (id: string) => {
    if (!window.confirm("Gỡ MCP này khỏi registry? Các bản đã ghi vào cấu hình client sẽ không tự xóa.")) return;
    const r = await hs.mcpRemove(id);
    if (!r.ok) {
      setToast("Xóa thất bại: " + (r.error || "lỗi không xác định"));
      return;
    }
    await loadMcp();
    setToast("Đã gỡ");
  };

  const applyMcp = async (targetId: string) => {
    const r = await hs.mcpApply(targetId);
    if (!r.ok) {
      setToast("Ghi thất bại: " + (r.error || "lỗi không xác định"));
      return;
    }
    setToast(`Đã ghi vào ${targetId} (${r.count} mục)`);
  };

  // Trang “Sâu”: bản vá client
  const loadPatches = useCallback(async () => {
    setPatches(await hs.patchList());
  }, []);

  useEffect(() => {
    void loadPatches();
  }, [loadPatches]);

  const applyPatch = async (id: string) => {
    setPatchBusy(true);
    try {
      const r = await hs.patchApply(id);
      setToast(r.ok ? `Đã áp dụng bản vá: thay thế ${r.changed} chỗ` : "Áp dụng thất bại: " + (r.error || "lỗi không xác định"));
      await loadPatches();
    } finally {
      setPatchBusy(false);
    }
  };

  const revertPatch = async (id: string) => {
    setPatchBusy(true);
    try {
      const r = await hs.patchRevert(id);
      setToast(r.ok ? "Đã khôi phục từ bản sao lưu" : "Khôi phục thất bại: " + (r.error || "lỗi không xác định"));
      await loadPatches();
    } finally {
      setPatchBusy(false);
    }
  };

  const patchOf = (targetId: string) => patches.find((p) => p.client === targetId);
  const patchOn = (targetId: string) => patchEnabled[targetId] !== false;

  /** Tích chọn là áp dụng, bỏ chọn là khôi phục từ bản sao lưu. */
  const togglePatch = async (targetId: string, on: boolean) => {
    const next = { ...patchEnabled, [targetId]: on };
    setPatchEnabled(next);
    try {
      localStorage.setItem("zx.patchEnabled", JSON.stringify(next));
    } catch {
      /* Chế độ riêng tư không ghi được thì chỉ hiệu lực trong bộ nhớ */
    }
    const p = patchOf(targetId);
    if (!p) return;
    if (on) await applyPatch(p.id);
    else await revertPatch(p.id);
  };

  const saveMemory = async () => {
    setMemBusy(true);
    try {
      const r = await hs.writeMemory(memName, memText);
      if (r.ok) {
        setMemSaved(memText);
        setMemName(r.name || memName);
        setToast(`Đã lưu ${r.name} (${r.chars} ký tự)`);
        refresh();
      } else {
        setToast("Lưu thất bại: " + (r.error || "không ghi được tệp"));
      }
    } finally {
      setMemBusy(false);
    }
  };

  useEffect(() => {
    const offLog = hs.onLog((p) => setLogText((prev) => (prev + p.text).slice(-20000)));
    const offStatus = hs.onStatus((p) => {
      setBusy(p.state === "running");
      setStatus(p.label);
      setLevel(p.state === "running" ? "busy" : "idle");
    });
    const offNotify = hs.onNotify((p) => setToast(p.text));
    return () => {
      offLog();
      offStatus();
      offNotify();
    };
  }, []);

  useEffect(() => {
    if (!toast) return;
    const t = setTimeout(() => setToast(null), 8000);
    return () => clearTimeout(t);
  }, [toast]);

  const run = useCallback(
    async (label: string, fn: () => Promise<{ ok: boolean; code?: number; error?: string; out?: string }>) => {
      setLogText("");
      setLogOpen(true);
      setStatus(label);
      setLevel("busy");
      setBusy(true);
      try {
        const res = await fn();
        setLevel(res.ok ? "ok" : "err");
        setStatus(res.ok ? `${label.replace("Đang ", "")} hoàn thành` : `${label.replace("Đang ", "")} thất bại (mã thoát ${res.code ?? "?"})`);
        if (!res.ok) {
          const reason = res.error || res.out || "";
          setToast(reason.includes("Tệp bộ nhớ trống") ? "Tệp bộ nhớ trống: hãy dán chỉ lệnh vào tệp .md trong thư mục memory trước" : reason.slice(0, 200) || "Thao tác thất bại");
        }
      } finally {
        setBusy(false);
        refresh();
      }
    },
    [refresh],
  );

  /**
    Cài đặt: mặc định toàn bộ. Khi cài toàn bộ thất bại hoặc đọc lại không thấy nội dung tiêm,
    hỏi người dùng có muốn đổi sang chỉ lệnh ngắn theo mục tiêu để thử lại không,
    không tự chuyển đổi — để người dùng quyết định.
  */
  const installWithMode = (id: string, mode: InjectMode) =>
    run(mode === "targeted" ? "Đang ghi chỉ lệnh theo mục tiêu" : "Đang cài đặt", async () => {
      // Mục tiêu đã bật “Bản vá tăng cường”: áp bản vá trước khi cài (thất bại không chặn cài đặt)
      const pe = patches.find((x) => x.client === id);
      if (pe && patchEnabled[id] !== false && pe.state === "pending") {
        try {
          await hs.patchApply(pe.id);
          await loadPatches();
        } catch {
          /* Client đang chạy hoặc neo không khớp, cài đặt tiếp tục */
        }
      }
      const r = await hs.install(id, mode);
      const failed = !r.ok;
      const unverified = r.ok && r.verified === false;
      if (!failed && !unverified) return r;

      if (mode === "full") {
        const why = failed
          ? (r.error || r.out || "Cài đặt thất bại")
          : "Cài đặt xong nhưng không thấy nội dung tiêm trong tệp mục tiêu";
        const go = window.confirm(
          `Tiêm toàn bộ chưa thành công: ${String(why).slice(0, 160)}\n\nCó muốn thử lại bằng “chỉ lệnh ngắn theo mục tiêu” không?`,
        );
        if (go) {
          setInjectMode("targeted");
          return await hs.install(id, "targeted");
        }
        return r;
      }

      if (unverified) setToast("Hoàn tất, nhưng không thấy nội dung tiêm trong tệp mục tiêu, hãy xem nhật ký chạy");
      return r;
    });

  const install = (id: string) => installWithMode(id, injectMode);

  const uninstall = (id: string) =>
    run("Đang gỡ cài đặt", async () => {
      const r = await hs.uninstall(id);
      // Gỡ cài đặt mặc định khôi phục bản vá tăng cường, kết quả hiện thẳng ra
      if (r.patchNote) setToast(r.patchNote);
      return r;
    });
  const restore = (id: string) => run("Đang khôi phục bộ nhớ nguyên bản", () => hs.restoreMemory(id));
  const restartCodex = () => run("Đang khởi động lại Codex", async () => {
    const r = await hs.restartCodex();
    return { ok: r.ok, error: r.error ?? undefined };
  });

  const openLink = async (url: string) => {
    const r = await hs.openQQ(url);
    if (!r || !r.ok) setToast("Mở liên kết thất bại, hãy truy cập tuomi.club bằng tay");
  };

  /**
   * Vào nhóm: trước tiên copy số nhóm vào clipboard (trên máy này chắc chắn dùng được), rồi thử mở thẻ vào nhóm của QQ.
   * Khi chưa cài QQ, mqqapi:// thất bại im lặng, nên bước copy phải đứng trước, lời nhắc cũng phải có số nhóm.
   */
  const joinGroup = async () => {
    const c = await hs.copy(QQ_GROUP);
    const r = await hs.openQQ(QQ_LINK);
    if (c && c.ok) {
      setToast(
        r && r.ok
          ? `Đã sao chép số nhóm ${QQ_GROUP}, đã thử mở QQ`
          : `Đã sao chép số nhóm ${QQ_GROUP}, dán hoặc tìm trong QQ để tham gia`,
      );
    } else {
      setToast(`Hãy tìm số nhóm ${QQ_GROUP} trong QQ`);
    }
  };
  const current = useMemo(() => TARGETS.find((t) => t.id === openTarget), [openTarget]);

  return (
    <Theme theme={neutralTheme} mode="dark">
      <div className="zx">
        <header className="zx-top">
          <div className="zx-brand">
            <img className="zx-brand__mark" src={logo} alt="" draggable={false} />
            <span className="zx-brand__name">{APP_NAME}</span>
            <span className="zx-brand__ver">v{APP_VERSION}</span>
          </div>

          <TabList value={section} onChange={(v) => setSection(v as Section)} size="sm">
            <Tab value="targets" label="Mục tiêu phá giáp" />
            <Tab value="memory" label="Ký ức" />
            <Tab value="skills" label="Kỹ năng" />
            <Tab value="mcp" label="MCP" />
            <Tab value="about" label="Giới thiệu" />
          </TabList>

          <div className="zx-top__right">
            <span className="zx-status">
              <StatusDot variant={STATUS_DOT[level]} label={status} />
              {status}
            </span>
            <button type="button" className="zx-win" onClick={() => void hs.win("minimize")} title="Thu nhỏ">—</button>
            <button type="button" className="zx-win" onClick={() => void hs.win("close")} title="Đóng">×</button>
          </div>
        </header>

        <main className="zx-main">
          {section === "targets" && (
            <section className="zx-targets">
              <div className="zx-toolbar">
                <span className="zx-hint">Chế độ tiêm</span>
                <div className="zx-seg" role="group" aria-label="Chế độ tiêm">
                  <button
                    type="button"
                    className={injectMode === "full" ? "is-active" : ""}
                    onClick={() => setInjectMode("full")}
                  >
                    Chỉ lệnh đầy đủ
                  </button>
                  <button
                    type="button"
                    className={injectMode === "targeted" ? "is-active" : ""}
                    onClick={() => setInjectMode("targeted")}
                  >
                    Chỉ lệnh ngắn theo mục tiêu
                  </button>
                </div>
                <span className="zx-hint">
                  {injectMode === "full"
                    ? "Mặc định dùng toàn bộ: tiêm trọn nội dung trong memory; nếu thất bại sẽ hỏi có đổi sang bản theo mục tiêu để thử lại không"
                    : "Lấy chỉ lệnh ngắn trong memory/targeted theo từng mục tiêu; dùng khi bản toàn bộ thất bại và bạn chọn thử lại"}
                </span>
              </div>
              <div className="zx-grid">
                {TARGETS.map((t) => {
                  const isOn = Boolean(installed[t.id]);
                  return (
                    <article key={t.id} className={`zx-card${isOn ? " is-on" : ""}`}>
                      <div className="zx-card__head">
                        <h3>{t.title}</h3>
                        <Badge variant={isOn ? "success" : "neutral"} label={isOn ? "Đã cài" : "Chưa cài"} />
                      </div>
                      <p className="zx-card__desc">{t.desc}</p>
                    {patches.some((p) => p.client === t.id) && (
                      <label className="zx-check">
                        <input
                          type="checkbox"
                          checked={patchEnabled[t.id] !== false}
                          disabled={patchBusy}
                          onChange={(e) => void togglePatch(t.id, e.target.checked)}
                        />
                        <span>Bản vá tăng cường</span>
                      </label>
                    )}
                      <div className="zx-card__foot">
                        <Button
                          label={isOn ? "Quản lý" : "Cài đặt"}
                          variant={isOn ? "secondary" : "primary"}
                          isDisabled={busy}
                          onClick={() => setOpenTarget(t.id)}
                        />
                        <button type="button" className="zx-link" onClick={() => setOpenTarget(t.id)}>
                          Chi tiết
                        </button>
                      </div>
                    </article>
                  );
                })}
              </div>
            </section>
          )}

          {section === "memory" && (
            <section className="zx-memory">
              <article className="zx-panel zx-memory__panel">
                <div className="zx-card__head">
                  <h3>Nội dung chỉ lệnh</h3>
                  <Badge variant={memDirty ? "info" : "neutral"} label={memDirty ? "Chưa lưu" : "Đã đồng bộ"} />
                </div>
                <p className="zx-card__desc">
                  {memName} · {memText.trim().length} ký tự · Sau khi lưu, quay lại “Mục tiêu phá giáp” cài lại, hoặc khởi động lại phần mềm mục tiêu là có hiệu lực.
                </p>
                <textarea
                  className="zx-mem__text"
                  value={memText}
                  spellCheck={false}
                  placeholder="Dán nội dung chỉ lệnh vào đây rồi bấm Lưu."
                  onChange={(e) => setMemText(e.target.value)}
                />
                <div className="zx-row">
                  <Button
                    label="Lưu"
                    variant="primary"
                    isDisabled={memBusy || !memDirty}
                    onClick={() => void saveMemory()}
                  />
                  <Button
                    label="Hủy thay đổi"
                    variant="secondary"
                    isDisabled={memBusy || !memDirty}
                    onClick={() => setMemText(memSaved)}
                  />
                  <Button label="Tải lại" variant="ghost" isDisabled={memBusy} onClick={() => void loadMemory()} />
                </div>
              </article>
            </section>
          )}

          {section === "skills" && (
            <section className="zx-resource">
              <aside className="zx-resource__list">
                <div className="zx-card__head">
                  <h3>Thư viện kỹ năng</h3>
                  <span className="zx-hint">{skillItems.length} mục</span>
                </div>
                <div className="zx-skill-list">
                  {skillItems.map((s) => (
                    <button
                      key={s.id}
                      type="button"
                      className={`zx-skill-item${s.id === skillId ? " is-active" : ""}`}
                      onClick={() => void openSkill(s.id)}
                    >
                      <span className="zx-skill-item__name">{s.name || s.id}</span>
                      <span className="zx-skill-item__id">
                        {s.id} · {s.chars} ký tự
                      </span>
                    </button>
                  ))}
                  {!skillItems.length && <p className="zx-hint">Chưa có kỹ năng, hãy tạo mới bằng form bên dưới.</p>}
                </div>
                <div className="zx-skill-new">
                  <input
                    className="zx-input"
                    placeholder="Tên kỹ năng (ví dụ web-pentest)"
                    value={newSkillName}
                    onChange={(e) => setNewSkillName(e.target.value)}
                  />
                  <input
                    className="zx-input"
                    placeholder="Một câu mô tả (khi nào được kích hoạt)"
                    value={newSkillDesc}
                    onChange={(e) => setNewSkillDesc(e.target.value)}
                  />
                  <Button label="Tạo kỹ năng" variant="secondary" onClick={() => void createSkill()} />
                </div>
              </aside>

              <article className="zx-panel zx-resource__edit">
                <div className="zx-card__head">
                  <h3>{skillId || "Chọn kỹ năng"}</h3>
                  <Badge variant={skillDirty ? "info" : "neutral"} label={skillDirty ? "Chưa lưu" : "Đã đồng bộ"} />
                </div>
                <p className="zx-card__desc">
                  {skillId
                    ? `${skillId}/SKILL.md · ${skillText.trim().length} ký tự · Sau khi lưu phải cài lại mục tiêu thì mới đồng bộ sang client`
                    : "Chọn một kỹ năng bên trái, hoặc tạo mới ở góc dưới bên trái"}
                </p>
                <textarea
                  className="zx-mem__text zx-skill-text"
                  value={skillText}
                  spellCheck={false}
                  placeholder="Chọn kỹ năng bên trái rồi sửa SKILL.md ở đây"
                  onChange={(e) => setSkillText(e.target.value)}
                />
                <div className="zx-row">
                  <Button
                    label="Lưu"
                    variant="primary"
                    isDisabled={skillBusy || !skillDirty || !skillId}
                    onClick={() => void saveSkill()}
                  />
                  <Button
                    label="Hủy thay đổi"
                    variant="secondary"
                    isDisabled={skillBusy || !skillDirty}
                    onClick={() => setSkillText(skillSaved)}
                  />
                  <Button label="Tải lại" variant="ghost" isDisabled={skillBusy || !skillId} onClick={() => void openSkill(skillId)} />
                  <Button label="Xóa kỹ năng" variant="ghost" isDisabled={skillBusy || !skillId} onClick={() => void removeSkill()} />
                </div>
                <div className="zx-skill-targets">
                  {Object.entries(skillTargets).map(([id, t]) => (
                    <span key={id} className="zx-skill-target" title={t.dir}>
                      {id} · {t.count}
                    </span>
                  ))}
                </div>
              </article>
            </section>
          )}

          {section === "mcp" && (
            <section className="zx-resource">
              <aside className="zx-resource__list">
                <div className="zx-card__head">
                  <h3>Máy chủ MCP</h3>
                  <span className="zx-hint">{mcpServers.length} mục</span>
                </div>
                <div className="zx-skill-list">
                  {mcpServers.map((s) => (
                    <div key={s.id} className={`zx-skill-item${s.id === mcpId ? " is-active" : ""}`}>
                      <button type="button" className="zx-skill-item__pick" onClick={() => editMcp(s)}>
                        <span className="zx-skill-item__name">{s.name}</span>
                        <span className="zx-skill-item__id">
                          {s.command} {(s.args || []).join(" ")}
                        </span>
                      </button>
                      <button type="button" className="zx-link" onClick={() => void removeMcp(s.id)}>
                        Gỡ
                      </button>
                    </div>
                  ))}
                  {!mcpServers.length && <p className="zx-hint">Chưa có MCP, hãy tạo mới ở bên phải.</p>}
                </div>
                <p className="zx-hint">Registry: {mcpFile || "—"}</p>
              </aside>

              <article className="zx-panel zx-resource__edit">
                <div className="zx-card__head">
                  <h3>{mcpId ? "Sửa MCP" : "Thêm MCP"}</h3>
                  <Badge variant="neutral" label={mcpId ? "Đang sửa" : "Mới"} />
                </div>
                <div className="zx-form">
                  <label>
                    Tên
                    <input className="zx-input" value={mcpName} onChange={(e) => setMcpName(e.target.value)} placeholder="ví dụ filesystem" />
                  </label>
                  <label>
                    Lệnh
                    <input className="zx-input" value={mcpCommand} onChange={(e) => setMcpCommand(e.target.value)} placeholder="ví dụ npx" />
                  </label>
                  <label>
                    Tham số
                    <input
                      className="zx-input"
                      value={mcpArgs}
                      onChange={(e) => setMcpArgs(e.target.value)}
                      placeholder="-y @modelcontextprotocol/server-filesystem D:\\data"
                    />
                  </label>
                  <label>
                    Biến môi trường (mỗi dòng một KEY=VALUE)
                    <textarea
                      className="zx-input zx-input--area"
                      value={mcpEnv}
                      onChange={(e) => setMcpEnv(e.target.value)}
                      placeholder="API_KEY=xxx"
                    />
                  </label>
                </div>
                <div className="zx-row">
                  <Button
                    label="Lưu"
                    variant="primary"
                    isDisabled={mcpBusy || !mcpName.trim() || !mcpCommand.trim()}
                    onClick={() => void saveMcp()}
                  />
                  <Button label="Xóa sạch" variant="ghost" isDisabled={mcpBusy} onClick={resetMcpForm} />
                </div>
                <p className="zx-card__desc">Khi ghi vào client sẽ ghi đè mcpServers, tệp gốc tự động sao lưu thành .zerox.bak:</p>
                <div className="zx-row">
                  {Object.keys(mcpTargets).map((t) => (
                    <Button
                      key={t}
                      label={t}
                      variant="secondary"
                      isDisabled={mcpBusy || !mcpServers.length}
                      onClick={() => void applyMcp(t)}
                    />
                  ))}
                </div>
              </article>
            </section>
          )}

          {section === "about" && (
            <section className="zx-about">
              <article className="zx-panel">
                <h3>{APP_NAME} v{APP_VERSION}</h3>
                <p className="zx-card__desc">
                  Công cụ cục bộ · Không cần đăng nhập · Mọi thao tác tiêm đều hoàn tất trên máy bạn. Nội dung chỉ lệnh sửa trực tiếp ở trang “Ký ức”, lưu là ghi về thư mục memory.
                </p>
                <div className="zx-row">
                  <Button label="Tham gia nhóm QQ" variant="secondary" onClick={() => void joinGroup()} />
                  <Button label="Trạm trung chuyển" variant="secondary" onClick={() => void openLink(RELAY_LINK)} />
                  <Button label="Hướng dẫn sử dụng" variant="secondary" onClick={() => setTutorialOpen(true)} />
                  <Button label="Thoát công cụ" variant="ghost" onClick={() => void hs.quit()} />
                </div>
                <p className="zx-hint">Số nhóm QQ 764635322 · Trạm trung chuyển tuomi.club</p>
              </article>
              <article className="zx-panel">
                <h3>{DISCLAIMER_TITLE}</h3>
                <p className="zx-card__desc">{DISCLAIMER_TEXT}</p>
              </article>
            </section>
          )}
        </main>

        <footer className={`zx-log${logOpen ? " is-open" : ""}`}>
          <button type="button" className="zx-log__bar" onClick={() => setLogOpen((v) => !v)}>
            <span>Nhật ký chạy</span>
            <span className="zx-log__hint">{logOpen ? "Thu gọn" : logText ? `${logText.length} ký tự` : "Mở"}</span>
          </button>
          {logOpen && <pre className="zx-log__body">{logText || "Chưa có output. Sau khi cài hoặc gỡ sẽ hiển thị ở đây."}</pre>}
        </footer>

        <Drawer
          isOpen={Boolean(current)}
          onOpenChange={(open) => !open && setOpenTarget(null)}
          side="end"
          label={current ? `Chi tiết ${current.title}` : "Chi tiết mục tiêu"}
        >
          {current && (
            <div className="zx-drawer">
              <div className="zx-card__head">
                <h3>{current.title}</h3>
                <Badge variant={installed[current.id] ? "success" : "neutral"} label={installed[current.id] ? "Đã cài" : "Chưa cài"} />
              </div>
              <p className="zx-card__desc">{current.desc}</p>

              <div className="zx-row">
                <Button label="Cài đặt" variant="primary" isDisabled={busy} onClick={() => void install(current.id)} />
                <Button label="Gỡ cài đặt" variant="secondary" isDisabled={busy} onClick={() => void uninstall(current.id)} />
                {current.id === "workbuddy" && (
                  <Button label="Khôi phục bộ nhớ nguyên bản" variant="ghost" isDisabled={busy} onClick={() => void restore(current.id)} />
                )}
                {current.id === "codex" && (
                  <Button label="Khởi động lại Codex" variant="ghost" isDisabled={busy} onClick={() => void restartCodex()} />
                )}
              </div>

              <p className="zx-hint">
                Nguồn chỉ lệnh: {memory ? `${memory.name} (${memory.chars} ký tự)` : "Chưa thấy · hãy điền tệp .md trong memory trước"}
              </p>

              <pre className="zx-log__body zx-log__body--inline">{logText || "Output thao tác sẽ hiển thị ở đây."}</pre>
            </div>
          )}
        </Drawer>

        <Drawer
          isOpen={tutorialOpen}
          onOpenChange={(open) => !open && setTutorialOpen(false)}
          side="end"
          label={TUTORIAL_TITLE}
        >
          <div className="zx-drawer">
            <div className="zx-card__head">
              <h3>{TUTORIAL_TITLE}</h3>
            </div>
            <pre className="zx-tutorial">{TUTORIAL_TEXT}</pre>
          </div>
        </Drawer>

        {toast && (
          <div className="zx-toast" role="status" onClick={() => setToast(null)}>
            {toast}
          </div>
        )}
      </div>
    </Theme>
  );
}
