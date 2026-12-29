"use client";

/**
 * Asher AI v3 — Claude-style chat over ONE local model (see lib/usecases.ts).
 *
 * Layout:  [sidebar: conversations] [main: chat column] [drawer: settings]
 * Data:    lib/usecases.ts (defaults) + lib/settings.ts (your overrides)
 *          lib/useConversations.ts (history, on disk)
 * Server:  app/api/chat/route.ts → LiteLLM :4000 → vllm-mlx
 */

import { FormEvent, KeyboardEvent, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { AssistantMessage } from "./AssistantMessage";
import { useDismiss } from "./useDismiss";
import { DEFAULT_USE_CASE_ID, MODEL_LABEL, USE_CASES } from "@/lib/usecases";
import { computeUsage } from "@/lib/context";
import { SettingsMap, effectiveUseCase, loadSettings, resetUseCase, saveSettings } from "@/lib/settings";
import { useLocalChat } from "@/lib/useLocalChat";
import { THEMES, useTheme } from "@/lib/theme";
import { StatusRail } from "./StatusRail";
import { inDesktopApp, reportBusy, restartServices } from "@/lib/desktop";
import { newId, useConversations } from "@/lib/useConversations";

export default function ChatPage() {
  const { messages, status, phase, error, send, stop, setMessages } = useLocalChat();
  const { theme, setTheme, effects, setEffects } = useTheme();
  const [problem, setProblem] = useState<string | null>(null);
  const { conversations, activeId, setActiveId, upsert, remove } = useConversations(setProblem);

  const [useCaseId, setUseCaseId] = useState(DEFAULT_USE_CASE_ID);
  const [input, setInput] = useState("");
  const [settings, setSettings] = useState<SettingsMap>({});
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [pickerOpen, setPickerOpen] = useState(false);
  const [convId, setConvId] = useState<string>(newId());
  const [webOn, setWebOn] = useState(false);
  const [ragOn, setRagOn] = useState(false);
  const [skills, setSkills] = useState<{ id: string; name: string; description: string }[]>([]);
  const [activeSkills, setActiveSkills] = useState<string[]>([]);
  const [skillsOpen, setSkillsOpen] = useState(false);
  // Projects
  const [projects, setProjects] = useState<{ id: string; name: string; fileCount: number }[]>([]);
  const [projectId, setProjectId] = useState<string | null>(null);
  const [projectPanel, setProjectPanel] = useState(false);
  const [projInstructions, setProjInstructions] = useState("");
  const [projFiles, setProjFiles] = useState<{ name: string; size: number; chars: number }[]>([]);
  const [projBusy, setProjBusy] = useState(false);
  // Chat attachments (📎)
  const [attachments, setAttachments] = useState<{ name: string; text: string; truncated: boolean; totalChars?: number }[]>([]);
  const [projKnowChars, setProjKnowChars] = useState(0);
  const [attachBusy, setAttachBusy] = useState(false);
  // Live service status (infrastructure truth — polled from /api/health, loopback only)
  const [health, setHealth] = useState<{ model: boolean; gateway: boolean; knowledge: boolean } | null>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const projFileInputRef = useRef<HTMLInputElement>(null);

  const chatRef = useRef<HTMLElement>(null);
  const pinnedRef = useRef(true); // following the newest text?
  const pickerRef = useRef<HTMLDivElement>(null);
  const skillsRef = useRef<HTMLDivElement>(null);
  useDismiss(pickerRef, pickerOpen, useCallback(() => setPickerOpen(false), []));
  useDismiss(skillsRef, skillsOpen, useCallback(() => setSkillsOpen(false), []));
  const inputRef = useRef<HTMLTextAreaElement>(null);

  useEffect(() => setSettings(loadSettings()), []);
  useEffect(() => {
    fetch("/api/skills")
      .then((r) => r.json())
      .then((d) => setSkills(d.skills ?? []))
      .catch(() => {});
    refreshProjects();
    const poll = () =>
      fetch("/api/health", { cache: "no-store" })
        .then((r) => r.json())
        .then(setHealth)
        .catch(() => setHealth({ model: false, gateway: false, knowledge: false }));
    poll();
    const t = setInterval(poll, 15000);
    return () => clearInterval(t);
  }, []);

  function refreshProjects() {
    fetch("/api/projects")
      .then((r) => r.json())
      .then((d) => setProjects(d.projects ?? []))
      .catch(() => {});
  }

  async function openProjectPanel() {
    if (!projectId) return;
    const d = await fetch(`/api/projects/${projectId}`).then((r) => r.json());
    setProjInstructions(d.instructions ?? "");
    setProjFiles(d.files ?? []);
    setProjectPanel(true);
  }

  async function createNewProject() {
    const name = prompt("Project name:");
    if (!name?.trim()) return;
    const d = await fetch("/api/projects", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name }),
    }).then((r) => r.json());
    refreshProjects();
    if (d.project?.id) {
      setProjectId(d.project.id);
      newChat();
    }
  }

  async function uploadProjectFile(f: File) {
    if (!projectId) return;
    setProjBusy(true);
    const form = new FormData();
    form.append("file", f);
    const d = await fetch(`/api/projects/${projectId}/files`, { method: "POST", body: form })
      .then((r) => r.json())
      .catch(() => ({ error: "upload failed" }));
    setProjBusy(false);
    if (d.error) setProblem(d.error);
    else {
      setProjFiles(d.files ?? []);
      refreshProjects();
    }
  }

  async function attachChatFile(f: File) {
    setAttachBusy(true);
    const form = new FormData();
    form.append("file", f);
    const d = await fetch("/api/extract", { method: "POST", body: form })
      .then((r) => r.json())
      .catch(() => ({ error: "extract failed" }));
    setAttachBusy(false);
    if (d.error) setProblem(d.error);
    else setAttachments((prev) => [...prev, d]);
  }
  // Follow the reply only while you are at the bottom. Scrolling up to read
  // must not be fought by every new token.
  useEffect(() => {
    const el = chatRef.current;
    if (el && pinnedRef.current) el.scrollTop = el.scrollHeight;
  }, [messages]);

  const active = useMemo(() => effectiveUseCase(useCaseId, settings), [useCaseId, settings]);
  const streaming = status === "streaming";
  useEffect(() => reportBusy(streaming && effects === "full"), [streaming, effects]);
  const modified = !!settings[useCaseId];

  // Project knowledge size (for the context meter) — refetch when project changes
  useEffect(() => {
    if (!projectId) { setProjKnowChars(0); return; }
    fetch(`/api/projects/${projectId}`)
      .then((r) => r.json())
      .then((d) => {
        const fileChars = (d.files ?? []).reduce((s: number, f: { chars: number }) => s + f.chars, 0);
        setProjKnowChars(Math.min(fileChars, 24000) + (d.instructions?.length ?? 0));
      })
      .catch(() => setProjKnowChars(0));
  }, [projectId]);

  // Live context-window usage estimate
  const usage = useMemo(
    () =>
      computeUsage({
        historyChars: messages.reduce((s, m) => s + m.content.length, 0),
        inputChars: input.length,
        attachmentChars: attachments.reduce((s, a) => s + a.text.length, 0),
        attachmentTruncated: attachments.some((a) => a.truncated),
        projectChars: projKnowChars,
        systemPromptChars: active.systemPrompt.length,
        maxTokens: active.params.maxTokens,
        ragOn,
        webOn,
      }),
    [messages, input, attachments, projKnowChars, active, ragOn, webOn],
  );

  function newChat() {
    setConvId(newId());
    setActiveId(null);
    setMessages([]);
    inputRef.current?.focus();
  }

  // The desktop app's menu: New Chat and Settings. It sends "stop" before closing,
  // so a reply cut off by quitting is saved as far as it got.
  const commands = useRef<Record<string, () => void>>({});
  commands.current = { "new-chat": newChat, settings: () => setDrawerOpen(true), stop };
  useEffect(() => {
    const run = (e: Event) => commands.current[(e as CustomEvent<string>).detail]?.();
    window.addEventListener("asher:command", run);
    return () => window.removeEventListener("asher:command", run);
  }, []);

  function openConversation(id: string) {
    const c = conversations.find((c) => c.id === id);
    if (!c) return;
    pinnedRef.current = true;
    setConvId(c.id);
    setActiveId(c.id);
    setUseCaseId(USE_CASES.some((u) => u.id === c.useCaseId) ? c.useCaseId : DEFAULT_USE_CASE_ID);
    setMessages(c.messages);
  }

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    let text = input.trim();
    if ((!text && attachments.length === 0) || streaming) return;
    if (webOn && !confirm("🌐 Web search sends your query to the internet (DuckDuckGo). Continue?")) return;
    // Embed 📎 attachments into the message (like pasting — no server state)
    if (attachments.length) {
      const blocks = attachments
        .map((a) => `[Attached file: ${a.name}${a.truncated ? " (truncated)" : ""}]\n${a.text}`)
        .join("\n\n");
      text = text ? `${text}\n\n${blocks}` : blocks;
    }
    setInput("");
    setAttachments([]);
    setProblem(null);
    pinnedRef.current = true;
    send(
      text,
      useCaseId,
      {
        systemPrompt: active.systemPrompt || undefined,
        params: {
          temperature: active.params.temperature,
          topP: active.params.topP,
          maxTokens: active.params.maxTokens,
        },
        web: webOn,
        rag: ragOn,
        skillIds: activeSkills,
        projectId: projectId ?? undefined,
      },
      (finalMsgs) => upsert(convId, useCaseId, finalMsgs, projectId ?? undefined),
    );
  }

  function onKeyDown(e: KeyboardEvent<HTMLTextAreaElement>) {
    if (e.key === "Enter" && !e.shiftKey) {
      e.preventDefault();
      (e.currentTarget.form as HTMLFormElement)?.requestSubmit();
    }
  }

  function updateSetting(patch: { systemPrompt?: string; params?: Record<string, number> }) {
    const next: SettingsMap = {
      ...settings,
      [useCaseId]: {
        systemPrompt: patch.systemPrompt ?? settings[useCaseId]?.systemPrompt,
        params: { ...settings[useCaseId]?.params, ...patch.params },
      },
    };
    setSettings(next);
    saveSettings(next);
  }

  return (
    <div className="app" data-phase={phase}>
      {/* ───────────── Sidebar ───────────── */}
      <aside className="sidebar">
        <div className="brand">
          <span className="brand-mark">✦</span> Asher&nbsp;AI
          <span className="brand-sub">{MODEL_LABEL} · local</span>
        </div>
        <button className="new-chat" onClick={newChat}>+ New chat</button>

        {/* Projects — Claude-style workspaces */}
        <div className="proj-head">
          <span>Projects</span>
          <button className="proj-add" onClick={createNewProject} title="New project" aria-label="New project">+</button>
        </div>
        <div className="proj-list">
          <button
            className={`proj ${projectId === null ? "active" : ""}`}
            onClick={() => { setProjectId(null); setProjectPanel(false); }}
          >
            ◇ Personal
          </button>
          {projects.map((p) => (
            <div key={p.id} className="proj-row">
            <button
              className={`proj ${projectId === p.id ? "active" : ""}`}
              onClick={() => setProjectId(p.id)}
              title={`${p.fileCount} knowledge file(s)`}
            >
              ▣ {p.name}
            </button>
            {projectId === p.id && (
              <button
                className="proj-gear"
                onClick={openProjectPanel}
                aria-label={`Instructions and files for ${p.name}`}
                title="Project instructions & files"
              >⚙</button>
            )}
            </div>
          ))}
        </div>

        <nav className="conv-list">
          {conversations
            .filter((c) => (projectId ? c.projectId === projectId : !c.projectId))
            .map((c) => (
            <div key={c.id} className={`conv ${c.id === activeId ? "active" : ""}`}>
              <button className="conv-title" onClick={() => openConversation(c.id)} title={c.title}>
                {c.title}
              </button>
              <button className="conv-del" onClick={() => {
                  if (!confirm(`Delete “${c.title}”? This cannot be undone.`)) return;
                  remove(c.id);
                  if (c.id === convId) newChat();
                }}
                aria-label={`Delete conversation ${c.title}`}>×</button>
            </div>
            ))}
          {conversations.filter((c) => (projectId ? c.projectId === projectId : !c.projectId)).length === 0 && (
            <p className="conv-empty">No conversations yet</p>
          )}
        </nav>
        <div className="sidebar-foot">
          <div>
            <span className={`lane-dot ${health?.model ? "on" : "off"}`} />{" "}
            {health === null ? "checking…" : health.model ? "model online" : "model offline"}
            {health && !health.model && (inDesktopApp()
              ? <> · <button type="button" className="link-btn" onClick={restartServices}>Restart</button></>
              : " — open Asher AI")}
            {health && !health.knowledge && health.model && <> · 📚 off</>}
          </div>
          <div>127.0.0.1 only · nothing leaves this Mac unless 🌐 is on</div>
        </div>
      </aside>

      {/* ───────────── Main column ───────────── */}
      <main className="main">
        <section
          className="chat"
          ref={chatRef}
          aria-label="Conversation"
          onScroll={(e) => {
            const el = e.currentTarget;
            pinnedRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 60;
          }}
        >
          {messages.length === 0 ? (
            <div className="hero">
              <div className="hero-mark">✦</div>
              <h1>What are we building{new Date().getHours() >= 18 ? " tonight" : ""}?</h1>
              <p className="hero-sub">
                {active.icon} <strong>{active.label}</strong>
                {active.alias && <> · <code>{active.alias}</code></>}
                {" · "}temp {active.params.temperature}
                {modified && <span className="modified"> · customized</span>}
              </p>
            </div>
          ) : (
            <div className="thread">
              {messages.map((m, i) => (
                <div key={i} className={`turn ${m.role}`}>
                  {m.role === "assistant" ? (
                    <AssistantMessage m={m} live={streaming && i === messages.length - 1} />
                  ) : (
                    <div className="bubble user-bubble">{m.content}</div>
                  )}
                </div>
              ))}
              {error && <div className="bubble error-bubble" role="alert">⚠️ {error}</div>}
            </div>
          )}
        </section>

        {/* ───────────── Composer ───────────── */}
        <form className="composer-wrap" onSubmit={onSubmit}>
          {problem && (
            <div className="lane-notice problem" role="alert">
              {problem}
              <button type="button" onClick={() => setProblem(null)} aria-label="Dismiss">×</button>
            </div>
          )}
          {/* What the system is doing right now, asserted by the hook, never guessed. */}
          <StatusRail phase={phase} offline={health ? !health.model : false} />

          {/* Context-window meter — everything the model will see vs. its 32k limit */}
          <div className={`ctx-meter ${usage.level}`}>
            <div className="ctx-bar">
              <div className="ctx-fill" style={{ width: `${usage.pct}%` }} />
            </div>
            <span className="ctx-label">
              context {usage.pct}% · ~{(usage.usedTokens / 1000).toFixed(1)}k / {(usage.totalTokens / 1000).toFixed(0)}k tokens
            </span>
            {usage.message && <span className="ctx-msg">⚠ {usage.message}</span>}
          </div>
          <div className="composer">
            {attachments.length > 0 && (
              <div className="attach-chips">
                {attachments.map((a, i) => (
                  <span key={i} className={`chip ${a.truncated ? "chip-warn" : ""}`}>
                    📄 {a.name}
                    {a.truncated && a.totalChars
                      ? ` — only first ${Math.round((a.text.length / a.totalChars) * 100)}% fits`
                      : ""}
                    <button type="button" aria-label={`Remove ${a.name}`} onClick={() => setAttachments((p) => p.filter((_, j) => j !== i))}>×</button>
                  </span>
                ))}
              </div>
            )}
            <textarea
              ref={inputRef}
              value={input}
              onChange={(e) => setInput(e.target.value)}
              onKeyDown={onKeyDown}
              placeholder="Message your local AI…"
              aria-label="Message"
              rows={2}
            />
            <div className="composer-bar">
              {/* 📎 attach — extract file text into this message */}
              <input
                ref={fileInputRef}
                type="file"
                hidden
                onChange={(e) => {
                  const f = e.target.files?.[0];
                  if (f) attachChatFile(f);
                  e.target.value = "";
                }}
              />
              <button
                type="button"
                className="tune-btn"
                onClick={() => fileInputRef.current?.click()}
                disabled={attachBusy}
                title="Attach a file (PDF, DOCX, text, code)"
                aria-label="Attach a file"
              >
                {attachBusy ? "…" : "📎"}
              </button>

              {/* Model picker — Claude-style dropdown */}
              <div className="picker" ref={pickerRef}>
                <button type="button" className="picker-btn" aria-expanded={pickerOpen} onClick={() => setPickerOpen(!pickerOpen)}>
                  {active.icon} {active.label} {modified && "•"} <span className="chev">▾</span>
                </button>
                {pickerOpen && (
                  <div className="picker-menu">
                    {USE_CASES.map((u) => (
                      <div key={u.id} className={`picker-row ${u.id === useCaseId ? "active" : ""}`}>
                        <button
                          type="button"
                          className={`picker-item ${u.id === useCaseId ? "active" : ""} ${!u.available ? "disabled" : ""}`}
                          disabled={!u.available}
                          onClick={() => { setUseCaseId(u.id); setPickerOpen(false); }}
                        >
                          <span className="pi-head">
                            {u.icon} {u.label}
                            <span className="restricted-badge"> NO GUARDRAILS</span>
                          </span>
                          {u.modelName && <span className="pi-model">{u.modelName}</span>}
                          <span className="pi-desc">{u.description}</span>
                        </button>
                      </div>
                    ))}
                  </div>
                )}
              </div>

              <button type="button" className="tune-btn" aria-expanded={drawerOpen} onClick={() => setDrawerOpen(!drawerOpen)} title="Tune this model">
                ⚙ Tune
              </button>

              {/* 🌐 Web search toggle — OFF by default; queries leave the box when ON */}
              <button
                type="button"
                className={`tune-btn web-btn ${webOn ? "on" : ""}`}
                aria-pressed={webOn}
                onClick={() => setWebOn(!webOn)}
                title={webOn ? "Web search ON — queries are sent to the internet" : "Web search OFF — fully local"}
              >
                🌐 Web{webOn ? " ✓" : ""}
              </button>

              {/* 📚 Vault RAG toggle — retrieval from the local index, fully on-box */}
              <button
                type="button"
                className={`tune-btn web-btn ${ragOn ? "on" : ""}`}
                aria-pressed={ragOn}
                onClick={() => setRagOn(!ragOn)}
                title={ragOn ? "Knowledge retrieval ON — answers cite your indexed notes (local)" : "Knowledge retrieval OFF"}
              >
                📚 Knowledge{ragOn ? " ✓" : ""}
              </button>

              {/* Skills picker */}
              <div className="picker" ref={skillsRef}>
                <button type="button" className="tune-btn" aria-expanded={skillsOpen} onClick={() => setSkillsOpen(!skillsOpen)}>
                  ✚ Skills{activeSkills.length > 0 ? ` (${activeSkills.length})` : ""}
                </button>
                {skillsOpen && (
                  <div className="picker-menu">
                    {skills.length === 0 && (
                      <div className="pi-desc" style={{ padding: 10 }}>
                        No skills yet. Drop .md files in ~/ai-lab/skills — first line becomes the description.
                      </div>
                    )}
                    {skills.map((s) => (
                      <button
                        key={s.id}
                        type="button"
                        className={`picker-item ${activeSkills.includes(s.id) ? "active" : ""}`}
                        onClick={() =>
                          setActiveSkills((prev) =>
                            prev.includes(s.id) ? prev.filter((x) => x !== s.id) : [...prev, s.id],
                          )
                        }
                      >
                        <span className="pi-head">{activeSkills.includes(s.id) ? "☑" : "☐"} {s.name}</span>
                        <span className="pi-desc">{s.description}</span>
                      </button>
                    ))}
                  </div>
                )}
              </div>

              <div className="spacer" />
              {streaming ? (
                <button type="button" className="send stop" onClick={stop}>■ Stop</button>
              ) : (
                <button type="submit" className="send" aria-label="Send" disabled={!input.trim() && attachments.length === 0}>↑</button>
              )}
            </div>
          </div>
        </form>
      </main>

      {/* ───────────── Project panel ───────────── */}
      {projectPanel && projectId && (
        <aside className="drawer">
          <div className="drawer-head">
            <h2>▣ {projects.find((p) => p.id === projectId)?.name ?? projectId}</h2>
            <button className="drawer-close" aria-label="Close" onClick={() => setProjectPanel(false)}>×</button>
          </div>
          <p className="drawer-desc">
            Instructions + knowledge files load into every chat in this project (capped at ~24k chars — RAG handles bigger corpora later).
          </p>

          <label className="field">
            <span>Project instructions</span>
            <textarea
              rows={7}
              value={projInstructions}
              onChange={(e) => setProjInstructions(e.target.value)}
              onBlur={() =>
                fetch(`/api/projects/${projectId}`, {
                  method: "PATCH",
                  headers: { "Content-Type": "application/json" },
                  body: JSON.stringify({ instructions: projInstructions }),
                })
              }
              placeholder="e.g. You are helping with the Zoryn AI storm-trades vertical. Always use the pricing from the attached catalog…"
            />
          </label>

          <div className="field">
            <span>Knowledge files ({projFiles.length})</span>
            <input
              ref={projFileInputRef}
              type="file"
              hidden
              onChange={(e) => {
                const f = e.target.files?.[0];
                if (f) uploadProjectFile(f);
                e.target.value = "";
              }}
            />
            <button className="reset" onClick={() => projFileInputRef.current?.click()} disabled={projBusy}>
              {projBusy ? "Uploading…" : "＋ Upload file (PDF, DOCX, text, code)"}
            </button>
            <div className="proj-files">
              {projFiles.map((f) => (
                <div key={f.name} className="proj-file">
                  <span className="pf-name" title={f.name}>📄 {f.name}</span>
                  <span className="pf-meta">{f.chars > 0 ? `${(f.chars / 1000).toFixed(1)}k chars` : "no text"}</span>
                  <button
                    className="conv-del"
                    style={{ visibility: "visible" }}
                    onClick={async () => {
                      const d = await fetch(
                        `/api/projects/${projectId}/files?name=${encodeURIComponent(f.name)}`,
                        { method: "DELETE" },
                      ).then((r) => r.json());
                      setProjFiles(d.files ?? []);
                      refreshProjects();
                    }}
                  >×</button>
                </div>
              ))}
            </div>
          </div>

          <p className="drawer-note">
            Stored at <code>~/ai-lab/projects/{projectId}/</code> — you can also drop files there directly.
          </p>
        </aside>
      )}

      {/* ───────────── Settings drawer ───────────── */}
      {drawerOpen && (
        <aside className="drawer">
          <div className="drawer-head">
            <h2>{active.icon} {active.label}</h2>
            <button className="drawer-close" aria-label="Close" onClick={() => setDrawerOpen(false)}>×</button>
          </div>
          <p className="drawer-desc">{active.description}</p>

          <label className="field">
            <span>System prompt <em>(the model&apos;s standing instructions)</em></span>
            <textarea
              rows={6}
              value={active.systemPrompt}
              onChange={(e) => updateSetting({ systemPrompt: e.target.value })}
            />
          </label>

          <label className="field">
            <span>Temperature — {active.params.temperature.toFixed(2)} <em>(0 = precise, 1+ = creative)</em></span>
            <input
              type="range" min={0} max={1.5} step={0.05}
              value={active.params.temperature}
              onChange={(e) => updateSetting({ params: { temperature: +e.target.value } })}
            />
          </label>

          <label className="field">
            <span>Top-p — {active.params.topP.toFixed(2)} <em>(nucleus sampling cutoff)</em></span>
            <input
              type="range" min={0.1} max={1} step={0.05}
              value={active.params.topP}
              onChange={(e) => updateSetting({ params: { topP: +e.target.value } })}
            />
          </label>

          <label className="field">
            <span>Max response tokens</span>
            <input
              type="number" min={64} max={16384} step={64}
              value={active.params.maxTokens}
              onChange={(e) => updateSetting({ params: { maxTokens: +e.target.value } })}
            />
          </label>

          <div className="field">
            <span>Theme</span>
            <div className="theme-grid" role="radiogroup" aria-label="Theme">
              {THEMES.map((t) => (
                <button
                  key={t.id}
                  type="button"
                  role="radio"
                  aria-checked={theme === t.id}
                  className={`theme-swatch ${theme === t.id ? "active" : ""}`}
                  onClick={() => setTheme(t.id)}
                  title={t.note}
                >
                  <span className="sw" aria-hidden="true">
                    <i style={{ background: t.swatch[0] }} />
                    <i style={{ background: t.swatch[1] }} />
                  </span>
                  <span className="sw-label">{t.label}</span>
                </button>
              ))}
            </div>
          </div>

          <label className="field toggle-field">
            <input
              type="checkbox"
              checked={effects === "full"}
              onChange={(e) => setEffects(e.target.checked ? "full" : "plain")}
            />
            <span>
              Depth and motion
              <em>Translucency and glow. Turn off if the browser competes with the model for the GPU.</em>
            </span>
          </label>

          <button
            className="reset"
            disabled={!modified}
            onClick={() => setSettings(resetUseCase(useCaseId, settings))}
          >
            Reset to defaults
          </button>
          <p className="drawer-note">
            Changes persist on this machine and apply to the next message. Defaults live in <code>lib/usecases.ts</code>.
          </p>
        </aside>
      )}
    </div>
  );
}
