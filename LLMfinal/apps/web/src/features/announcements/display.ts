import type { AnnouncementSummary, LanguageCode } from "@/types/api";

export interface CardText {
  title: string;
  /** null = no preview to show (never the original's preview under a translated title) */
  preview: string | null;
  /** language of `title` / `preview` (for the `lang` attribute) */
  language: LanguageCode;
  /** the reader's language differs from the original and no approved translation exists */
  translationUnavailable: boolean;
}

/**
 * What an announcement card or row shows for a reader in `locale`. The API sends `display_title` / `display_excerpt`
 * only for a reviewer-approved translation of the current text; otherwise the original title and preview are shown.
 */
export function cardText(a: AnnouncementSummary, locale: string): CardText {
  if (a.display_title) {
    return {
      title: a.display_title,
      preview: a.display_excerpt ?? null,
      language: a.display_language ?? (locale as LanguageCode),
      translationUnavailable: false,
    };
  }
  return {
    title: a.title,
    preview: a.excerpt || null,
    language: a.original_language,
    translationUnavailable: locale !== a.original_language,
  };
}
