"use client";

/**
 * Admin → Agents → Monitoring: every desk that checks official websites on its own, at a glance. Switches (server,
 * emergency stop), the scheduler's last call, each desk's Korea-time slot, last checks, failures, what was found and
 * what waits for review, the running check, and "Check now". Students never reach this page; the API checks again.
 */
import { useEffect, useState } from "react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { Loader2, OctagonX, Play, RefreshCw } from "lucide-react";
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { ErrorState, LoadingState } from "@/components/shared/states";
import { agentApi, fmtKst, type MonitoringDesk, type MonitoringOverview } from "@/features/ai-office/agent-api";
import { CHARACTERS } from "@/features/ai-office/characters";
import { MonitoringStateChip, ScheduleEditor, frequencyKey } from "@/features/ai-office/monitoring-controls";
import { useAction } from "@/lib/use-action";
import { useApi } from "@/lib/use-api";

const POLL_MS = 5000;

export function MonitoringTab() {
  const t = useTranslations("admin.agents.monitoring");
  const { data, error, loading, reload } = useApi<MonitoringOverview>("admin-monitoring", () => agentApi.monitoringOverview());
  const running = data?.desks.some((d) => d.running) ?? false;
  useEffect(() => {                       // follow a running check without a manual refresh
    if (!running) return;
    const id = setTimeout(reload, POLL_MS);
    return () => clearTimeout(id);
  }, [running, data, reload]);
  if (loading && !data) return <LoadingState rows={6} />;
  if (error) return <ErrorState error={error} onRetry={reload} />;
  if (!data) return null;
  return (
    <div className="space-y-4" data-testid="monitoring-dashboard">
      <p className="text-sm text-muted-foreground">{t("intro")}</p>
      <GlobalCards data={data} onChanged={reload} />
      <div className="flex items-center justify-between gap-2">
        <p className="text-xs text-muted-foreground">{t("timesKst")}</p>
        <Button size="sm" variant="outline" onClick={reload}><RefreshCw className="size-4" aria-hidden /> {t("refresh")}</Button>
      </div>
      <Table>
        <TableHeader><TableRow>
          <TableHead>{t("col.desk")}</TableHead><TableHead>{t("col.automatic")}</TableHead><TableHead>{t("col.nextCheck")}</TableHead>
          <TableHead>{t("col.lastSuccess")}</TableHead><TableHead>{t("col.lastFailure")}</TableHead><TableHead>{t("col.sources")}</TableHead>
          <TableHead>{t("col.found")}</TableHead><TableHead>{t("col.waiting")}</TableHead><TableHead>{t("col.now")}</TableHead>
          <TableHead><span className="sr-only">{t("col.actions")}</span></TableHead>
        </TableRow></TableHeader>
        <TableBody>
          {data.desks.map((d) => <DeskRow key={d.agent_id} d={d} slotWindow={data.window_kst} onChanged={reload} />)}
        </TableBody>
      </Table>
      <Card><CardContent className="space-y-1 p-4 text-sm" data-testid="monitoring-reuse">
        <p className="font-semibold">{t("reuseTitle")}</p>
        <p className="text-muted-foreground">{t("reuse", { names: data.reuse.filter((r) => r.mode === "reuses").map((r) => r.name).join(", ") })}</p>
        {data.reuse.filter((r) => r.mode === "escalates").map((r) => (
          <p key={r.agent_id} className="text-muted-foreground">{t("escalates", { name: r.name })}</p>
        ))}
        <p className="text-muted-foreground">{t("interval", { hours: data.source_min_interval_hours })}</p>
      </CardContent></Card>
    </div>
  );
}

function GlobalCards({ data, onChanged }: { data: MonitoringOverview; onChanged: () => void }) {
  const t = useTranslations("admin.agents.monitoring");
  const action = useAction();
  const [confirming, setConfirming] = useState(false);
  const [note, setNote] = useState("");
  const stop = data.stop;
  async function setStop(stopped: boolean) {
    const ok = await action.run(() => agentApi.setMonitoringStop(stopped, note));
    if (ok !== undefined) { setConfirming(false); setNote(""); onChanged(); }
  }
  const ai = data.ai;
  return (
    <div className="space-y-3">
      {stop.stopped && (
        <Alert variant="destructive" data-testid="stop-alert">
          <AlertTitle>{t("stopOnTitle")}</AlertTitle>
          <AlertDescription>{stop.from_env ? t("stopFromEnv") : stop.note ? t("stopNote", { note: stop.note }) : t("stopOn")}</AlertDescription>
        </Alert>
      )}
      {!data.server_switch && (
        <Alert variant="warning" data-testid="server-off-alert"><AlertTitle>{t("serverOffTitle")}</AlertTitle><AlertDescription>{t("serverOff")}</AlertDescription></Alert>
      )}
      <ul className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <li><Card><CardContent className="space-y-1 p-4 text-sm" data-testid="card-server">
          <p className="font-semibold">{t("serverSwitch")}</p>
          <p className={data.server_switch ? "text-emerald-700" : "text-amber-700"}>{data.server_switch ? t("on") : t("off")}</p>
          <p className="text-xs text-muted-foreground">{t("serverHow")}</p>
        </CardContent></Card></li>
        <li><Card className={stop.stopped ? "border-red-300" : undefined}><CardContent className="space-y-2 p-4 text-sm" data-testid="card-stop">
          <p className="font-semibold">{t("stop")}</p>
          <p className={stop.stopped ? "font-semibold text-red-700" : "text-emerald-700"}>{stop.stopped ? t("stopActive") : t("off")}</p>
          {stop.from_env ? <p className="text-xs text-muted-foreground">{t("stopFromEnv")}</p>
            : stop.switch_available === false ? <p className="text-xs text-muted-foreground">{t("stopUnavailable")}</p>
              : stop.stopped ? (
                <Button size="sm" variant="outline" disabled={action.busy} onClick={() => void setStop(false)} data-testid="resume-monitoring">
                  <Play className="size-4" aria-hidden /> {t("resume")}
                </Button>
              ) : confirming ? (
                <div className="space-y-1.5" data-testid="stop-confirm">
                  <p className="text-xs">{t("stopConfirm")}</p>
                  <label className="block text-xs">
                    <span className="sr-only">{t("stopReason")}</span>
                    <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} placeholder={t("stopReason")}
                      className="h-8 w-full rounded-md border border-input bg-background px-2 text-xs" />
                  </label>
                  <div className="flex gap-1.5">
                    <Button size="sm" variant="destructive" disabled={action.busy} onClick={() => void setStop(true)} data-testid="stop-confirm-yes">
                      {action.busy && <Loader2 className="size-3 animate-spin" aria-hidden />} {t("stopButton")}
                    </Button>
                    <Button size="sm" variant="ghost" onClick={() => setConfirming(false)}>{t("cancel")}</Button>
                  </div>
                </div>
              ) : (
                <Button size="sm" variant="outline" onClick={() => setConfirming(true)} data-testid="stop-monitoring">
                  <OctagonX className="size-4" aria-hidden /> {t("stopButton")}
                </Button>
              )}
        </CardContent></Card></li>
        <li><Card className={!data.scheduler_configured ? "border-amber-300" : undefined}><CardContent className="space-y-1 p-4 text-sm" data-testid="card-scheduler">
          <p className="font-semibold">{t("scheduler")}</p>
          <p>{data.scheduler_last_call_at ? t("schedulerLast", { when: fmtKst(data.scheduler_last_call_at) }) : t("schedulerNever")}</p>
          <p className="text-xs text-muted-foreground">{data.scheduler_configured ? t("window", { window: data.window_kst }) : t("schedulerMissing")}</p>
        </CardContent></Card></li>
        <li><Card><CardContent className="space-y-1 p-4 text-sm" data-testid="card-ai">
          <p className="font-semibold">{t("ai")}</p>
          <p>{ai.summaries_enabled.length === 0 ? t("aiOff") : t("aiLine", { count: ai.calls_today ?? 0,
            cost: ai.estimated_cost_today_usd === null || ai.estimated_cost_today_usd === undefined ? t("aiUnknownCost") : `US$${ai.estimated_cost_today_usd.toFixed(4)}` })}</p>
          <p className="text-xs text-muted-foreground">{ai.background_ai_stopped ? t("aiStopped") : t("aiHow")}</p>
        </CardContent></Card></li>
      </ul>
      {action.error && <ErrorState error={action.error} />}
    </div>
  );
}

function DeskRow({ d, slotWindow, onChanged }: { d: MonitoringDesk; slotWindow: string; onChanged: () => void }) {
  const t = useTranslations("admin.agents.monitoring");
  const tAuto = useTranslations("office.ws.auto");
  const action = useAction();
  const [editing, setEditing] = useState(false);
  const character = CHARACTERS.find((c) => c.id === d.character_id);
  const s = d.schedule;
  const p = d.running?.progress;
  async function checkNow() {
    if (!s) return;
    await action.run(() => agentApi.createTask(d.agent_id, s.task_type, {}));
    onChanged();
  }
  return (
    <>
      <TableRow data-testid={`monitoring-${d.agent_id}`}>
        <TableCell>
          <span className="font-semibold">{d.name}</span>
          <span className="block text-xs text-muted-foreground">{d.title}</span>
        </TableCell>
        <TableCell className="text-xs">
          {s ? <>
            <MonitoringStateChip state={s.state} />
            <span className="mt-0.5 block text-muted-foreground">{s.time_kst ? tAuto("slot", { time: s.time_kst,
              frequency: tAuto.has(`freq.${frequencyKey(s.interval_minutes)}`) ? tAuto(`freq.${frequencyKey(s.interval_minutes)}`) : "" }) : "—"}</span>
            {Boolean(s.late_minutes) && <span className="block text-amber-700">{tAuto("lateShort", { minutes: s.late_minutes ?? 0 })}</span>}
          </> : "—"}
        </TableCell>
        <TableCell className="text-xs">{s?.state === "active" && s.next_run_at ? fmtKst(s.next_run_at) : "—"}</TableCell>
        <TableCell className="text-xs">{d.sources.last_success_at ? fmtKst(d.sources.last_success_at) : "—"}</TableCell>
        <TableCell className="text-xs">
          {d.sources.last_failure ? <span className="text-red-700">{d.sources.last_failure.source}: {d.sources.last_failure.error ?? "—"}</span>
            : d.last_check?.status === "failed" ? <span className="text-red-700">{d.last_check.error_code}</span> : "—"}
          {s?.last_error && <span className="block text-red-700">{s.last_error}</span>}
        </TableCell>
        <TableCell className="text-xs">
          {d.sources.total === 0 ? <span className="text-muted-foreground">{t("noSources")}</span> : t("sourcesLine", { enabled: d.sources.enabled, total: d.sources.total })}
          {d.sources.failing > 0 && <span className="block text-red-700">{t("failing", { count: d.sources.failing })}</span>}
        </TableCell>
        <TableCell className="text-xs">{t("foundLine", { fresh: d.items.new_7d, changed: d.items.changed_7d })}</TableCell>
        <TableCell className="text-xs font-semibold" data-testid={`waiting-${d.agent_id}`}>{d.items.awaiting_review}</TableCell>
        <TableCell className="text-xs" data-testid={`now-${d.agent_id}`}>
          {d.running ? (d.running.status === "queued" ? t("queued")
            : t("checking", { done: p?.sources_done ?? 0, total: p?.sources_total ?? 0 }))
            : d.last_check ? t("lastCheck", { status: tAuto(`status.${d.last_check.status}`), fresh: d.last_check.new_count ?? 0,
              changed: d.last_check.updated_count ?? 0, by: tAuto(d.last_check.scheduled ? "by.schedule" : "by.manual") })
              : t("idle")}
        </TableCell>
        <TableCell>
          <div className="flex flex-wrap justify-end gap-1">
            <Button size="sm" variant="outline" disabled={action.busy || Boolean(d.running) || !s || d.sources.enabled === 0}
              onClick={() => void checkNow()} data-testid={`check-${d.agent_id}`}>
              {action.busy && <Loader2 className="size-3 animate-spin" aria-hidden />} {t("checkNow")}
            </Button>
            {s && <Button size="sm" variant="ghost" onClick={() => setEditing((v) => !v)} data-testid={`edit-${d.agent_id}`}>{t("edit")}</Button>}
            {character && <Button asChild size="sm" variant="ghost"><Link href={`/ai-office?desk=${character.id}`}>{t("open")}</Link></Button>}
          </div>
          {action.error && <p role="alert" className="text-xs text-red-700">{action.error.message}</p>}
        </TableCell>
      </TableRow>
      {editing && s && (
        <TableRow>
          <TableCell colSpan={10}>
            <ScheduleEditor schedule={s} slotWindow={slotWindow} onSaved={() => { setEditing(false); onChanged(); }} />
          </TableCell>
        </TableRow>
      )}
    </>
  );
}
