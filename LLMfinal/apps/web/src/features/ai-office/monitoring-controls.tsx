"use client";

/**
 * Controls shared by a desk's Sources tab and Admin → Agents → Monitoring: the state of a desk's automatic checks and
 * the schedule editor (Korea-time slot inside the scheduler window, frequency, on / off). Every change goes to an
 * admin endpoint, which checks the role again and validates the time.
 */
import { useState } from "react";
import { useTranslations } from "next-intl";
import { Loader2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import {
  SCHEDULE_INTERVALS, agentApi, slotOptions, type MonitoredSchedule, type ScheduleStateName,
} from "@/features/ai-office/agent-api";
import { ApiError } from "@/lib/api";
import { cn } from "@/lib/utils";

export function MonitoringStateChip({ state }: { state: ScheduleStateName }) {
  const t = useTranslations("office.ws.schedule");
  return (
    <span data-testid="monitoring-state" data-state={state}
      className={cn("rounded-full px-2 py-0.5 text-[11px] font-bold",
        state === "active" ? "bg-emerald-100 text-emerald-900"
          : state === "stopped" ? "bg-red-100 text-red-900"
            : state === "off_on_server" || state === "paused" ? "bg-amber-100 text-amber-900"
              : "bg-muted text-muted-foreground")}>
      {t(`states.${state}`)}
    </span>
  );
}

export function frequencyKey(minutes: number | null | undefined): string {
  return SCHEDULE_INTERVALS.includes((minutes ?? 0) as (typeof SCHEDULE_INTERVALS)[number]) ? String(minutes) : "other";
}

export function ScheduleEditor({ schedule, slotWindow, onSaved, compact = false }: {
  schedule: MonitoredSchedule & { id?: string }; slotWindow?: string; onSaved: () => void; compact?: boolean;
}) {
  const t = useTranslations("office.ws.auto");
  const tAgent = useTranslations("office.agent");
  const options = slotOptions(slotWindow);
  const [time, setTime] = useState(schedule.time_kst ?? options[0] ?? "05:00");
  const [interval, setIntervalValue] = useState(String(schedule.interval_minutes ?? 1440));
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const dirty = time !== (schedule.time_kst ?? "") || interval !== String(schedule.interval_minutes ?? "");
  if (!schedule.id) return null;
  const id = schedule.id;
  const run = async (patch: Parameters<typeof agentApi.updateSchedule>[1]) => {
    setBusy(true);
    setError(null);
    try {
      await agentApi.updateSchedule(id, patch);
      setConfirming(false);
      onSaved();
    } catch (e) {
      setError(e instanceof ApiError ? e.code : "generic");
    } finally {
      setBusy(false);
    }
  };
  const freq = t.has(`freq.${interval}`) ? t(`freq.${interval}`) : interval;
  return (
    <div className={cn("space-y-2", compact && "text-xs")} data-testid="schedule-editor">
      <div className="flex flex-wrap items-end gap-2">
        <label className="flex flex-col gap-0.5 text-xs">
          <span className="font-semibold">{t("time")}</span>
          <select value={time} onChange={(e) => setTime(e.target.value)} data-testid="schedule-time"
            className="h-9 rounded-md border border-input bg-background px-2 text-sm">
            {!options.includes(time) && <option value={time}>{time}</option>}
            {options.map((o) => <option key={o} value={o}>{o}</option>)}
          </select>
        </label>
        <label className="flex flex-col gap-0.5 text-xs">
          <span className="font-semibold">{t("frequency")}</span>
          <select value={interval} onChange={(e) => setIntervalValue(e.target.value)} data-testid="schedule-frequency"
            className="h-9 rounded-md border border-input bg-background px-2 text-sm">
            {!SCHEDULE_INTERVALS.map(String).includes(interval) && <option value={interval}>{interval}</option>}
            {SCHEDULE_INTERVALS.map((m) => <option key={m} value={String(m)}>{t(`freq.${m}`)}</option>)}
          </select>
        </label>
        {dirty && (
          <Button size="sm" variant="outline" className="h-9" disabled={busy} data-testid="schedule-save"
            onClick={() => void run({ time_kst: time, interval_minutes: Number(interval) })}>
            {busy && <Loader2 className="size-3 animate-spin" aria-hidden />} {t("save")}
          </Button>
        )}
        {!confirming && (
          <Button size="sm" variant={schedule.enabled ? "outline" : "default"} className="h-9" disabled={busy}
            role="switch" aria-checked={Boolean(schedule.enabled)} data-testid="schedule-toggle"
            onClick={() => (schedule.enabled ? void run({ enabled: false }) : setConfirming(true))}>
            {schedule.enabled ? t("turnOff") : t("turnOn")}
          </Button>
        )}
      </div>
      {!compact && <p className="text-[11px] text-muted-foreground">{t("windowHint", { window: slotWindow ?? "05:00-08:00" })}</p>}
      {confirming && (
        <div className="space-y-1.5 rounded-lg bg-amber-50 p-2 text-xs text-amber-950 dark:bg-amber-950/30 dark:text-amber-100"
          data-testid="schedule-confirm">
          <p>{t("confirmOn", { frequency: freq, time })}</p>
          <div className="flex gap-1.5">
            <Button size="sm" className="h-8 text-xs" disabled={busy} data-testid="schedule-confirm-yes"
              onClick={() => void run({ enabled: true, ...(dirty ? { time_kst: time, interval_minutes: Number(interval) } : {}) })}>
              {t("turnOn")}
            </Button>
            <Button size="sm" variant="ghost" className="h-8 text-xs" onClick={() => setConfirming(false)}>{tAgent("cancel")}</Button>
          </div>
        </div>
      )}
      {error && <p role="alert" className="text-xs text-red-700">
        {t.has(`errors.${error}`) ? t(`errors.${error}`) : tAgent.has(`errors.${error}`) ? tAgent(`errors.${error}`) : tAgent("errors.generic")}
      </p>}
    </div>
  );
}
