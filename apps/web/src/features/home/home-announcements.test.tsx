import { beforeEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import { NextIntlClientProvider } from "next-intl";
import { deepMerge } from "@/lib/i18n/merge";
import en from "@/messages/en.json";
import idMessages from "@/messages/id.json";
import koMessages from "@/messages/ko.json";
import type { AnnouncementSummary, LanguageCode, Page } from "@/types/api";

const get = vi.fn();
vi.mock("@/lib/api", async (orig) => {
  const mod = await orig<typeof import("@/lib/api")>();
  return { ...mod, api: { ...mod.api, get: (...a: unknown[]) => get(...a) } };
});

import { HomeAnnouncements } from "@/features/home/home-announcements";

type Dict = { [key: string]: string | Dict };
const MESSAGES: Record<string, object> = {
  en, id: deepMerge(en as Dict, idMessages as Dict), ko: deepMerge(en as Dict, koMessages as Dict),
};
const home = (locale: string) => (
  <NextIntlClientProvider locale={locale} messages={MESSAGES[locale] as never}>
    <HomeAnnouncements />
  </NextIntlClientProvider>
);

const exam: AnnouncementSummary = {
  id: "exam", title: "기말평가 안내", category: "university-announcements", target_audience: null, event_date: null,
  deadline: "2026-12-11", published_at: "2026-11-20T00:00:00Z", status: "active", original_language: "ko",
  available_languages: ["en", "id", "ko"], excerpt: "[2026학년도 2학기 기말평가 안내] 2026학년도 2학기 기말평가와 관련하여",
  is_test_data: false,
  source: { title: "SCH", organization: "SCH", url: null, authority_type: "official_university", scope: "university" },
};
const dorm: AnnouncementSummary = {
  ...exam, id: "dorm", title: "[생활관] 2026 동계방학 생활관 입사생 모집 안내", deadline: "2026-12-09",
  available_languages: ["ko"], excerpt: "1) 거주 생활관 : 글로벌빌리지",
};
const TEXT: Record<string, [string, string]> = {
  en: ["Final Exam Guidelines", "[Guidance for the Final Exam in the Second Semester of 2026]"],
  id: ["Panduan Ujian Akhir Semester", "[Panduan Ujian Akhir Semester Genap 2026]"],
};

/** The API as the backend answers: approved translations only, for the requested display_language. */
function serve() {
  get.mockImplementation(async (_p: string, q: { display_language: LanguageCode }): Promise<Page<AnnouncementSummary>> => {
    const lang = q.display_language;
    const items = [exam, dorm].map((a) => (a.id === "exam" && TEXT[lang])
      ? { ...a, display_title: TEXT[lang][0], display_title_status: "verified" as const, display_excerpt: TEXT[lang][1],
          display_language: lang }
      : { ...a, display_title: null, display_title_status: null, display_excerpt: null, display_language: a.original_language });
    return { items, total: items.length, page: 1, page_size: 20 };
  });
}

const latest = () => screen.getByRole("heading", { name: /Latest announcements|Pengumuman terbaru|최신 공지/ })
  .closest("section")!;
const deadlines = () => document.getElementById("deadlines-h")!.closest("section")!;

beforeEach(() => {
  get.mockReset();
});

describe("Home: Latest announcements and Important deadlines follow the site language", () => {
  it("English: approved English title and preview, Korean original + note where no translation exists", async () => {
    serve();
    render(home("en"));
    expect(await screen.findByRole("link", { name: "Final Exam Guidelines" })).toHaveAttribute("href", "/announcements/exam");
    expect(get).toHaveBeenCalledWith("/api/v1/announcements", { status: "active", page_size: 20, display_language: "en" });
    const cards = within(latest());
    expect(cards.getByText(TEXT.en[1])).toBeInTheDocument();
    expect(cards.queryByText(/2026학년도 2학기 기말평가와/)).toBeNull();            // no Korean preview under English
    expect(cards.getByRole("link", { name: dorm.title })).toBeInTheDocument();  // fallback: the original…
    expect(cards.getAllByTestId("card-translation-unavailable")).toHaveLength(1); // …with a discreet note
    // deadlines: localized title, same link, same date
    const d = within(deadlines());
    expect(d.getByRole("link", { name: /Final Exam Guidelines/ })).toHaveAttribute("href", "/announcements/exam");
    expect(d.getByRole("link", { name: /Final Exam Guidelines/ })).toHaveTextContent("Dec 11, 2026");
    expect(d.getByRole("link", { name: /동계방학/ })).toHaveAttribute("href", "/announcements/dorm");
  });

  it("Indonesian: approved Indonesian title and preview", async () => {
    serve();
    render(home("id"));
    expect(await screen.findByRole("link", { name: "Panduan Ujian Akhir Semester" })).toBeInTheDocument();
    expect(get).toHaveBeenCalledWith("/api/v1/announcements", { status: "active", page_size: 20, display_language: "id" });
    expect(within(latest()).getByText(TEXT.id[1])).toBeInTheDocument();
    expect(within(latest()).getByTestId("card-translation-unavailable")).toHaveTextContent("Terjemahan belum tersedia");
  });

  it("Korean: the originals, no 'not available' notes", async () => {
    serve();
    render(home("ko"));
    expect(await within(document.body).findAllByRole("link", { name: "기말평가 안내" })).not.toHaveLength(0);
    expect(within(latest()).getByText(exam.excerpt)).toBeInTheDocument();
    expect(screen.queryByTestId("card-translation-unavailable")).toBeNull();
  });

  it("switching the site language refetches and updates the cards at once", async () => {
    serve();
    const view = render(home("en"));
    await screen.findByRole("link", { name: "Final Exam Guidelines" });
    view.rerender(home("id"));
    expect(await screen.findByRole("link", { name: "Panduan Ujian Akhir Semester" })).toBeInTheDocument();
    expect(screen.queryByText("Final Exam Guidelines")).toBeNull();
    expect(get).toHaveBeenLastCalledWith("/api/v1/announcements", { status: "active", page_size: 20, display_language: "id" });
    view.rerender(home("ko"));
    expect(await screen.findByText(exam.excerpt)).toBeInTheDocument();
    expect(screen.queryByText("Panduan Ujian Akhir Semester")).toBeNull();
  });
});
