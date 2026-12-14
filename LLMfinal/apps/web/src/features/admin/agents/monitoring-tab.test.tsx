import { beforeEach, describe, expect, it, vi } from "vitest";
import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { renderWithIntl } from "@/test/utils";
import ko from "@/messages/ko.json";

type Call = { method: string; path: string; body?: unknown };
const calls: Call[] = [];
let backend: (c: Call) => unknown = () => ({});
vi.mock("@/lib/api", async (orig) => {
  const mod = await orig<typeof import("@/lib/api")>();
  const handle = async (c: Call) => {
    calls.push(c);
    const out = backend(c);
    if (out instanceof mod.ApiError) throw out;
    return out;
  };
  return { ...mod, api: { ...mod.api,
    get: (path: string) => handle({ method: "GET", path }),
    post: (path: string, body?: unknown) => handle({ method: "POST", path, body }),
    put: (path: string, body?: unknown) => handle({ method: "PUT", path, body }),
    patch: (path: string, body?: unknown) => handle({ method: "PATCH", path, body }) } };
});

import { MonitoringTab } from "@/features/admin/agents/monitoring-tab";

const stop = { stopped: false, from_env: false, switch_available: true, note: null, changed_at: null };
const sched = (agent: string, extra: object = {}) => ({ id: `s-${agent}`, task_type: "guidance_discovery", enabled: false, state: "disabled",
  time_kst: "05:40", interval_minutes: 1440, next_run_at: null, last_run_at: null, last_success_at: null, last_error: null,
  late_minutes: null, missed_slots: null, params: {}, ...extra });
const desk = (agent_id: string, name: string, character_id: string, extra: object = {}) => ({ agent_id, name, title: `${name} desk`, character_id,
  paused: false, schedule: sched(agent_id),
  sources: { total: 2, enabled: 2, failing: 0, blocked: 0, last_checked_at: null, last_success_at: null, last_failure: null },
  items: { new_7d: 0, changed_7d: 0, awaiting_review: 0 }, running: null, last_check: null, ...extra });
let overview: Record<string, unknown>;

beforeEach(() => {
  calls.length = 0;
  overview = {
    checked_at: "2026-11-28T00:00:00Z", timezone: "Asia/Seoul", window_kst: "05:00-08:00", server_switch: true,
    scheduler_configured: true, scheduler_last_call_at: "2026-11-27T20:02:00Z", stop, source_min_interval_hours: 20,
    ai: { summaries_enabled: [], calls_today: 0, estimated_cost_today_usd: 0, background_ai_stopped: false }, plan: [],
    desks: [
      desk("announcement", "Robo", "guide-bot", { schedule: sched("announcement", { task_type: "announcement_discovery", enabled: true, state: "active",
        time_kst: "05:00", next_run_at: "2026-11-28T20:00:00Z", last_success_at: "2026-11-27T20:01:00Z" }),
      items: { new_7d: 5, changed_7d: 1, awaiting_review: 4 },
      last_check: { status: "completed", completed_at: "2026-11-27T20:01:00Z", scheduled: true, error_code: null, error_message: null, new_count: 2, updated_count: 1 } }),
      desk("immigration", "Yuna", "visa", { running: { task_id: "t9", status: "running", stage: "checking", started_at: null, scheduled: false,
        progress: { sources_total: 6, sources_done: 2 } },
      sources: { total: 6, enabled: 6, failing: 1, blocked: 0, last_checked_at: null, last_success_at: null,
        last_failure: { at: "2026-11-27T20:41:00Z", source: "하이코리아 공지사항", error: "http_503: The site responded with HTTP 503.", failures: 2 } } }),
      desk("topik", "Seo", "topik", { sources: { total: 0, enabled: 0, failing: 0, blocked: 0, last_checked_at: null, last_success_at: null, last_failure: null } }),
    ],
    reuse: [{ agent_id: "reception", name: "Hana", title: "", mode: "reuses" }, { agent_id: "supporter-en", name: "Alex", title: "", mode: "reuses" },
      { agent_id: "support-coordinator", name: "Sumin", title: "", mode: "escalates" }],
  };
  backend = (c) => {
    if (c.path === "/api/v1/admin/monitoring") return overview;
    if (c.path === "/api/v1/admin/monitoring/stop") return { ...stop, stopped: (c.body as { stopped: boolean }).stopped };
    if (c.method === "POST") return { id: "t10", status: "queued" };
    if (c.method === "PATCH") return { ...sched("topik"), ...(c.body as object) };
    return {};
  };
});

describe("Admin: monitoring dashboard", () => {
  it("shows every monitoring desk with its slot, next check, failures, found and waiting items, and the running check", async () => {
    renderWithIntl(<MonitoringTab />);
    const robo = await screen.findByTestId("monitoring-announcement");
    expect(within(robo).getByTestId("monitoring-state")).toHaveAttribute("data-state", "active");
    expect(robo.textContent).toContain("Daily at 05:00 (Korea time)");
    expect(within(robo).getByTestId("waiting-announcement")).toHaveTextContent("4");
    expect(robo.textContent).toContain("5 new, 1 changed");
    expect(within(robo).getByTestId("now-announcement").textContent).toContain("Completed: 2 new, 1 changed (automatic)");
    const yuna = screen.getByTestId("monitoring-immigration");
    expect(within(yuna).getByTestId("now-immigration")).toHaveTextContent("Checking 2 of 6 sources");
    expect(yuna.textContent).toContain("하이코리아 공지사항: http_503");
    expect(within(yuna).getByTestId("check-immigration")).toBeDisabled();          // one check per desk at a time
    expect(within(screen.getByTestId("monitoring-topik")).getByTestId("check-topik")).toBeDisabled();   // no source yet
    expect(screen.getByTestId("card-scheduler").textContent).toContain("window 05:00-08:00");
    expect(screen.getByTestId("monitoring-reuse").textContent).toContain("Hana, Alex answer from approved knowledge");
    expect(screen.getByTestId("monitoring-reuse").textContent).toContain("Sumin hands requests to people");
    expect(screen.queryByTestId("server-off-alert")).toBeNull();
  });

  it("starts a manual check and edits a desk's schedule through the admin API", async () => {
    renderWithIntl(<MonitoringTab />);
    const user = userEvent.setup();
    await user.click(await screen.findByTestId("check-announcement"));
    await waitFor(() => expect(calls.find((c) => c.method === "POST")).toMatchObject(
      { path: "/api/v1/agents/announcement/tasks", body: { task_type: "announcement_discovery", params: {} } }));
    await user.click(screen.getByTestId("edit-topik"));
    const editor = await screen.findByTestId("schedule-editor");
    await user.selectOptions(within(editor).getByTestId("schedule-time"), "06:00");
    await user.selectOptions(within(editor).getByTestId("schedule-frequency"), "2880");
    await user.click(within(editor).getByTestId("schedule-save"));
    await waitFor(() => expect(calls.find((c) => c.method === "PATCH")).toMatchObject(
      { path: "/api/v1/admin/agent-schedules/s-topik", body: { time_kst: "06:00", interval_minutes: 2880 } }));
  });

  it("turns a desk on only after a confirmation", async () => {
    renderWithIntl(<MonitoringTab />);
    const user = userEvent.setup();
    await user.click(await screen.findByTestId("edit-topik"));
    const editor = await screen.findByTestId("schedule-editor");
    await user.click(within(editor).getByTestId("schedule-toggle"));
    expect(calls.some((c) => c.method === "PATCH")).toBe(false);
    expect(within(editor).getByTestId("schedule-confirm").textContent).toContain("nothing is published automatically");
    await user.click(within(editor).getByTestId("schedule-confirm-yes"));
    await waitFor(() => expect(calls.find((c) => c.method === "PATCH")?.body).toEqual({ enabled: true }));
  });

  it("the emergency stop needs a confirmation and is shown when it is on", async () => {
    renderWithIntl(<MonitoringTab />);
    const user = userEvent.setup();
    await user.click(await screen.findByTestId("stop-monitoring"));
    expect(calls.some((c) => c.method === "PUT")).toBe(false);
    await user.type(screen.getByPlaceholderText("Reason (optional)"), "site maintenance");
    await user.click(screen.getByTestId("stop-confirm-yes"));
    await waitFor(() => expect(calls.find((c) => c.method === "PUT")).toMatchObject(
      { path: "/api/v1/admin/monitoring/stop", body: { stopped: true, note: "site maintenance" } }));
  });

  it("explains a stop set on the server and a switched-off server, in Korean", async () => {
    overview = { ...overview, server_switch: false, stop: { ...stop, stopped: true, from_env: true } };
    renderWithIntl(<MonitoringTab />, "ko", ko);
    expect(await screen.findByTestId("stop-alert")).toHaveTextContent("서버의 MONITORING_STOP");
    expect(screen.getByTestId("server-off-alert")).toHaveTextContent("서버에서 자동 확인이 꺼져 있어요");
    expect(screen.queryByTestId("stop-monitoring")).toBeNull();               // cannot be overridden from the page
    expect(screen.getByTestId("monitoring-announcement").textContent).toContain("매일 05:00 (한국 시간)");
  });
});
