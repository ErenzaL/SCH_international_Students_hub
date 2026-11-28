"use client";

import Link from "next/link";
import { useLocale, useTranslations } from "next-intl";
import { ArrowLeft, BadgeCheck, CalendarClock, ExternalLink, Languages, ShieldCheck, Users } from "lucide-react";
import { Badge } from "@/components/ui/badge";
import { Label, Select } from "@/components/ui/input";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import {
  AnnouncementStatusBadge,
  AuthorityBadge,
  ScopeBadge,
  TestDataBadge,
} from "@/components/shared/badges";
import { ErrorState, LoadingState } from "@/components/shared/states";
import { api } from "@/lib/api";
import { LOCALE_LABELS, LOCALES } from "@/lib/constants";
import { contentLanguage } from "@/lib/doc-translation";
import { useSetLocale } from "@/lib/i18n/use-set-locale";
import { useApi } from "@/lib/use-api";
import { useCategoryName } from "@/lib/use-category-name";
import { formatDate, formatDateTime } from "@/lib/utils";
import type { AnnouncementDetail as Detail, LanguageCode } from "@/types/api";

// Release 1: announcements get reviewed translations only in Korean, English and Indonesian
const NOT_OFFERED: LanguageCode[] = ["vi", "zh-CN"];

/**
 * One announcement. The ORIGINAL is always shown in full (it is the official text); a reviewer-approved translation
 * into the site language follows below it. The language is the one global site preference: the header switcher and
 * "Read in" here change the same setting, and the page follows it without a reload.
 */
export function AnnouncementDetail({ id }: { id: string }) {
  const t = useTranslations("announcements");
  const c = useTranslations("common");
  const tr = useTranslations("knowledge.tr");
  const locale = useLocale();
  const setLocale = useSetLocale();
  const categoryName = useCategoryName();
  const lang = contentLanguage(null, locale);
  const { data: a, error, loading, reload } = useApi<Detail>(`announcement:${id}:${lang}`, () =>
    api.get<Detail>(`/api/v1/announcements/${encodeURIComponent(id)}`, { lang }),
  );
  // only a reviewer-approved translation of the current text into THIS language (the API sends nothing else)
  const shown = a?.translation && a.translation.status === "verified" && a.translation.language === lang
    && lang !== a.original_language ? a.translation : null;
  const fallback = !!a && !shown && lang !== a.original_language;
  const originalLabel = a ? LOCALE_LABELS[a.original_language] ?? a.original_language : "";   // native: "한국어"
  const originalName = a ? languageName(a.original_language, locale) : "";                    // in a sentence: "Korean"

  return (
    <div className="mx-auto max-w-4xl px-4 py-8">
      <Link href="/announcements" className="mb-4 inline-flex items-center gap-1 text-sm text-primary hover:underline">
        <ArrowLeft className="size-4" /> {t("backToList")}
      </Link>
      {loading && <LoadingState rows={4} />}
      {!loading && error && <ErrorState error={error} onRetry={reload} />}
      {!loading && a && (
        <article className="space-y-6">
          <header className="space-y-3">
            <div className="flex flex-wrap items-center gap-2">
              <AnnouncementStatusBadge status={a.status} />
              <Badge variant="outline">{categoryName(a.category)}</Badge>
              {a.is_test_data && <TestDataBadge />}
            </div>
            <h1 lang={shown ? lang : a.original_language} className="text-2xl font-bold tracking-tight md:text-3xl"
                data-testid="announcement-title">{shown ? shown.title : a.title}</h1>
            <div className="space-y-1">
              <Label htmlFor="ann-lang" className="flex items-center gap-1 text-xs text-muted-foreground">
                <Languages className="size-3.5" aria-hidden /> {tr("readIn")}
              </Label>
              {/* the site language itself (same preference as the header), not a page-only setting */}
              <Select id="ann-lang" value={lang} onChange={(e) => setLocale(e.target.value)} className="w-auto">
                {LOCALES.map((l) => (
                  <option key={l} value={l} lang={l}>{LOCALE_LABELS[l]}{l === a.original_language ? ` · ${tr("originalShort")}` : ""}</option>
                ))}
              </Select>
            </div>
            {a.is_test_data && (
              <p className="rounded-md border border-amber-200 bg-amber-50 p-3 text-sm text-amber-900">
                {t("testDataNote")}
              </p>
            )}
          </header>

          <Card>
            <CardContent className="grid gap-4 p-5 sm:grid-cols-2">
              <Fact label={t("published")} value={formatDate(a.published_at, locale)} />
              <Fact
                icon={<CalendarClock className="size-4" aria-hidden />}
                label={t("deadline")}
                value={formatDate(a.deadline, locale)}
              />
              <Fact label={t("eventDate")} value={formatDate(a.event_date, locale)} />
              <Fact
                icon={<Users className="size-4" aria-hidden />}
                label={t("targetAudience")}
                value={a.target_audience ?? "—"}
              />
            </CardContent>
          </Card>

          {fallback && (
            <p className="flex items-start gap-2 text-sm text-muted-foreground" data-testid="fallback-notice">
              <Languages className="mt-0.5 size-4 shrink-0" aria-hidden />
              {NOT_OFFERED.includes(lang)
                ? t("translationNotOffered", { language: LOCALE_LABELS[lang], original: originalName })
                : t("translationNotAvailable", { language: LOCALE_LABELS[lang], original: originalName })}
            </p>
          )}

          {/* 1. the official original, always first and complete */}
          <section aria-labelledby="orig-h" className="space-y-2" data-testid="announcement-original">
            <h2 id="orig-h" className="text-sm font-semibold uppercase tracking-wide text-muted-foreground">
              {t("originalSection")} · <span lang={a.original_language}>{originalLabel}</span>
            </h2>
            <div lang={a.original_language} data-testid={shown ? undefined : "announcement-body"}
                 className="whitespace-pre-wrap break-words rounded-lg border border-border bg-card p-5 leading-relaxed">
              {shown && <p className="mb-3 font-semibold">{a.title}</p>}
              {a.body}
            </div>
          </section>

          {/* 2. the reviewer-approved translation into the reader's language, below the original */}
          {shown && (
            <section aria-labelledby="tr-h" className="space-y-2" data-testid="announcement-translation">
              <h2 id="tr-h" className="flex flex-wrap items-center gap-x-2 text-sm font-semibold uppercase tracking-wide text-muted-foreground">
                <span>{t("translationSection", { language: LOCALE_LABELS[lang] })}</span>{" "}
                <span aria-hidden>·</span>{" "}
                <span className="inline-flex items-center gap-1 normal-case tracking-normal text-emerald-700" data-testid="translation-status">
                  <BadgeCheck className="size-4" aria-hidden /> {t("reviewedStatus")}
                  {shown.reviewed_at && <>{" "}<span className="font-normal text-muted-foreground">· {formatDate(shown.reviewed_at, locale)}</span></>}
                </span>
              </h2>
              <div lang={lang} data-testid="announcement-body"
                   className="whitespace-pre-wrap break-words rounded-lg border border-border bg-card p-5 leading-relaxed">
                {shown.body}
              </div>
              <p className="text-xs text-muted-foreground">{t("officialOriginalNote", { language: originalName })}</p>
            </section>
          )}

          <section aria-labelledby="src-h">
            <Card>
              <CardHeader>
                <CardTitle id="src-h" className="flex items-center gap-2">
                  <ShieldCheck className="size-5 text-primary" aria-hidden /> {t("sourceAndVerification")}
                </CardTitle>
              </CardHeader>
              <CardContent className="space-y-3 text-sm">
                <div className="flex flex-wrap gap-2">
                  <ScopeBadge scope={a.source.scope} />
                  <AuthorityBadge authority={a.source.authority_type} />
                </div>
                <dl className="grid gap-3 sm:grid-cols-2">
                  <Fact label={t("sourceTitle")} value={a.source.title} />
                  <Fact label={t("organization")} value={a.source.organization} />
                  <Fact label={t("sourcePublished")} value={formatDate(a.source_published_at, locale)} />
                  <Fact label={t("verifiedAt")} value={formatDateTime(a.verified_at, locale)} />
                </dl>
                {a.source.url ? (
                  <a
                    href={a.source.url}
                    target="_blank"
                    rel="noopener noreferrer"
                    className="inline-flex items-center gap-1 break-all font-medium text-primary hover:underline"
                  >
                    <ExternalLink className="size-4 shrink-0" aria-hidden /> {t("officialSource")}
                  </a>
                ) : (
                  <p className="text-muted-foreground">{c("noSourceUrl")}</p>
                )}
              </CardContent>
            </Card>
          </section>
        </article>
      )}
    </div>
  );
}

/** A language's name in the reader's language ("Korean", "Korea", "한국어"), for use inside a sentence. */
function languageName(code: string, uiLocale: string): string {
  try {
    return new Intl.DisplayNames([uiLocale], { type: "language" }).of(code) ?? LOCALE_LABELS[code as LanguageCode] ?? code;
  } catch {
    return LOCALE_LABELS[code as LanguageCode] ?? code;
  }
}

function Fact({ label, value, icon }: { label: string; value: string; icon?: React.ReactNode }) {
  return (
    <div>
      <dt className="flex items-center gap-1 text-xs font-medium uppercase tracking-wide text-muted-foreground">
        {icon}
        {label}
      </dt>
      <dd className="mt-0.5 text-sm">{value}</dd>
    </div>
  );
}
