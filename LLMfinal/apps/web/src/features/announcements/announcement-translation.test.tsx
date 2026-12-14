import { beforeEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { NextIntlClientProvider } from "next-intl";
import { renderWithIntl } from "@/test/utils";
import { deepMerge } from "@/lib/i18n/merge";
import { LOCALE_COOKIE, LOCALE_STORAGE_KEY } from "@/lib/constants";
import en from "@/messages/en.json";
import idMessages from "@/messages/id.json";
import koMessages from "@/messages/ko.json";
import viMessages from "@/messages/vi.json";
import type { AnnouncementDetail, AnnouncementSummary, AnnouncementTranslationView } from "@/types/api";

const get = vi.fn();
vi.mock("@/lib/api", async (orig) => {
  const mod = await orig<typeof import("@/lib/api")>();
  return { ...mod, api: { ...mod.api, get: (...a: unknown[]) => get(...a) } };
});
const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh, push: vi.fn() }), usePathname: () => "/" }));

import { AnnouncementDetail as Detail } from "@/features/announcements/announcement-detail";
import { AnnouncementCard } from "@/features/announcements/announcement-card";

type Dict = { [key: string]: string | Dict };
const MESSAGES: Record<string, object> = {
  en,
  id: deepMerge(en as Dict, idMessages as Dict),
  ko: deepMerge(en as Dict, koMessages as Dict),
  vi: deepMerge(en as Dict, viMessages as Dict),
};
const page = (locale: string) => (
  <NextIntlClientProvider locale={locale} messages={MESSAGES[locale] as never}>
    <Detail id="a1" />
  </NextIntlClientProvider>
);

const KO_BODY = "[2026학년도 2학기 기말평가 안내]\n기말평가 기간: 2026. 12. 7.(월) ~ 12. 11.(금)";
const base: AnnouncementDetail = {
  id: "a1", title: "기말평가 안내", category: "university-announcements", target_audience: null, event_date: null,
  deadline: "2026-12-11", published_at: "2026-11-20T00:00:00Z", status: "active", original_language: "ko",
  available_languages: ["en", "id", "ko"], excerpt: "[2026학년도 2학기 기말평가 안내]", is_test_data: false,
  source: { title: "SCH", organization: "SCH", url: null, authority_type: "official_university", scope: "university" },
  body: KO_BODY, source_published_at: null, verified_at: null, version_id: "v1", translations: [], translation: null,
};
const verified = (language: "en" | "id", title: string, body: string): AnnouncementTranslationView => ({
  status: "verified", language, title, body, high_risk: false, reviewed_at: "2026-11-28T03:00:00Z", generated_at: null,
});
const EN = verified("en", "Final Exam Guidelines", "Final exam period: December 7 ~ 11, 2026.");
const ID = verified("id", "Panduan Ujian Akhir Semester", "Periode ujian akhir: 7 ~ 11 Desember 2026.");

function serveApproved() {
  get.mockImplementation(async (_p: string, q?: { lang: string }) =>
    q?.lang === "en" ? { ...base, translation: EN } : q?.lang === "id" ? { ...base, translation: ID } : base);
}

beforeEach(() => {
  get.mockReset();
  refresh.mockClear();
  localStorage.clear();
  document.cookie = `${LOCALE_COOKIE}=; path=/; max-age=0`;
});

describe("announcement detail: the Korean original first, the approved translation below", () => {
  it("English: translated heading, Korean original section, then the reviewed English translation", async () => {
    serveApproved();
    render(page("en"));
    expect(await screen.findByTestId("announcement-title")).toHaveTextContent("Final Exam Guidelines");
    expect(get).toHaveBeenLastCalledWith("/api/v1/announcements/a1", { lang: "en" });
    const original = screen.getByTestId("announcement-original");
    const translation = screen.getByTestId("announcement-translation");
    expect(within(original).getByRole("heading")).toHaveTextContent("Original announcement · 한국어");
    expect(original).toHaveTextContent("기말평가 안내");                         // the original title and full text
    expect(original).toHaveTextContent("기말평가 기간: 2026. 12. 7.(월) ~ 12. 11.(금)");
    expect(within(translation).getByRole("heading")).toHaveTextContent(/English translation · Reviewed/);
    expect(screen.getByTestId("translation-status")).toHaveTextContent("Nov 28, 2026");
    expect(screen.getByTestId("announcement-body")).toHaveTextContent("Final exam period: December 7 ~ 11, 2026.");
    // Korean comes BEFORE the translation in the page
    expect(original.compareDocumentPosition(translation) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(screen.queryByTestId("fallback-notice")).toBeNull();
    expect(screen.getByTestId("announcement-body")).toHaveAttribute("lang", "en");
    expect(translation).toHaveTextContent("The Korean original above is the official text.");
  });

  it("Indonesian: the Indonesian heading and translation, labelled in Indonesian, below the Korean original", async () => {
    serveApproved();
    render(page("id"));
    expect(await screen.findByTestId("announcement-title")).toHaveTextContent("Panduan Ujian Akhir Semester");
    expect(within(screen.getByTestId("announcement-original")).getByRole("heading")).toHaveTextContent("Pengumuman asli · 한국어");
    expect(within(screen.getByTestId("announcement-translation")).getByRole("heading"))
      .toHaveTextContent(/Terjemahan Bahasa Indonesia · Ditinjau/);
    expect(screen.getByTestId("announcement-body")).toHaveTextContent("Periode ujian akhir");
    expect(screen.getByTestId("announcement-original")).toHaveTextContent("기말평가 기간");
  });

  it("Korean: the original once, no translation section and no duplicate text", async () => {
    serveApproved();
    render(page("ko"));
    expect(await screen.findByTestId("announcement-title")).toHaveTextContent("기말평가 안내");
    expect(get).toHaveBeenLastCalledWith("/api/v1/announcements/a1", { lang: "ko" });
    expect(screen.queryByTestId("announcement-translation")).toBeNull();
    expect(screen.queryByTestId("fallback-notice")).toBeNull();
    expect(screen.getAllByText(/기말평가 기간/)).toHaveLength(1);
    expect(screen.getAllByText("기말평가 안내")).toHaveLength(1);                // heading only, not repeated
    expect(within(screen.getByTestId("announcement-original")).getByRole("heading")).toHaveTextContent("원문 · 한국어");
  });

  it("no approved translation: the Korean original with a small 'not available yet' notice, no empty section", async () => {
    get.mockResolvedValue(base);
    render(page("en"));
    expect(await screen.findByTestId("fallback-notice"))
      .toHaveTextContent("English translation not available yet. The Korean original is shown.");
    expect(screen.getByTestId("announcement-title")).toHaveTextContent("기말평가 안내");
    expect(screen.getByTestId("announcement-body")).toHaveTextContent("기말평가 기간");
    expect(screen.queryByTestId("announcement-translation")).toBeNull();
  });

  it("Vietnamese (not offered for announcements): the original with a 'not translated' note", async () => {
    get.mockResolvedValue(base);
    render(page("vi"));
    expect(await screen.findByTestId("fallback-notice")).toHaveTextContent(/chưa được dịch/);
    expect(screen.getByTestId("announcement-body")).toHaveTextContent("기말평가 기간");
  });

  it("never shows an unreviewed machine translation, even if one reached the page", async () => {
    get.mockResolvedValue({ ...base, translation: { ...EN, status: "machine", title: "MACHINE TITLE", body: "MACHINE BODY" } });
    render(page("en"));
    expect(await screen.findByTestId("fallback-notice")).toBeInTheDocument();
    expect(screen.queryByText(/MACHINE/)).toBeNull();
    expect(screen.queryByTestId("announcement-translation")).toBeNull();
  });

  it("follows the global language when it changes while the page is open (no reload, no sign-out)", async () => {
    serveApproved();
    const view = render(page("en"));
    expect(await screen.findByTestId("announcement-title")).toHaveTextContent("Final Exam Guidelines");
    view.rerender(page("id"));                                          // the header switcher changed the site language
    expect(await screen.findByText("Panduan Ujian Akhir Semester")).toBeInTheDocument();
    expect(get).toHaveBeenLastCalledWith("/api/v1/announcements/a1", { lang: "id" });
    expect(screen.getByTestId("announcement-body")).toHaveTextContent("Periode ujian akhir");
    view.rerender(page("ko"));
    expect(await screen.findByRole("heading", { name: "원문 · 한국어" })).toBeInTheDocument();
    expect(get).toHaveBeenLastCalledWith("/api/v1/announcements/a1", { lang: "ko" });
    expect(screen.queryByTestId("announcement-translation")).toBeNull();
  });

  it("'Read in' changes the one site-wide preference (cookie + storage), not a separate page setting", async () => {
    serveApproved();
    render(page("en"));
    await screen.findByTestId("announcement-translation");
    const select = screen.getByLabelText(/Read in/);
    expect(select).toHaveValue("en");
    await userEvent.setup().selectOptions(select, "id");
    expect(document.cookie).toContain(`${LOCALE_COOKIE}=id`);
    expect(localStorage.getItem(LOCALE_STORAGE_KEY)).toBe("id");
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("stacks the two texts (full width, never side by side)", async () => {
    serveApproved();
    render(page("en"));
    const translation = await screen.findByTestId("announcement-translation");
    const article = translation.closest("article")!;
    expect(article.className).not.toMatch(/grid-cols|flex-row/);
    expect(translation.parentElement).toBe(screen.getByTestId("announcement-original").parentElement);
  });
});

describe("announcement cards", () => {
  const card: AnnouncementSummary = { ...base };

  it("approved translation: translated title and preview, same link, no Korean text", () => {
    renderWithIntl(<AnnouncementCard announcement={{ ...card, display_title: "Final Exam Guidelines",
      display_title_status: "verified", display_excerpt: "[Guidance for the Final Exam]", display_language: "en" }} />);
    expect(screen.getByRole("link", { name: "Final Exam Guidelines" })).toHaveAttribute("href", "/announcements/a1");
    expect(screen.getByText("[Guidance for the Final Exam]")).toHaveAttribute("lang", "en");
    expect(screen.queryByText(/기말평가/)).toBeNull();
    expect(screen.queryByTestId("card-translation-unavailable")).toBeNull();
  });

  it("no approved translation: the original title and preview with a discreet note", () => {
    renderWithIntl(<AnnouncementCard announcement={{ ...card, display_title: null, display_language: "ko" }} />);
    expect(screen.getByRole("link", { name: "기말평가 안내" })).toHaveAttribute("lang", "ko");
    expect(screen.getByTestId("card-translation-unavailable")).toHaveTextContent("Translation not available yet");
    expect(screen.getByText("[2026학년도 2학기 기말평가 안내]")).toBeInTheDocument();
  });

  it("Korean reader: the original, no note", () => {
    renderWithIntl(<AnnouncementCard announcement={{ ...card, display_title: null, display_language: "ko" }} />,
      "ko", MESSAGES.ko);
    expect(screen.getByRole("link", { name: "기말평가 안내" })).toBeInTheDocument();
    expect(screen.queryByTestId("card-translation-unavailable")).toBeNull();
  });
});
