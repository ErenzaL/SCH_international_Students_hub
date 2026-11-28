"use client";

import { useCallback } from "react";
import { useRouter } from "next/navigation";
import { matchLocale } from "@/lib/i18n/merge";
import { saveLocalePreference } from "@/lib/i18n/preference";

/**
 * Change the site language. There is ONE preference (cookie read by the server + localStorage); every language
 * control (header switcher, an announcement's "Read in") goes through here, then the page re-renders in place.
 */
export function useSetLocale(): (value: string) => void {
  const router = useRouter();
  return useCallback(
    (value: string) => {
      const next = matchLocale(value);
      if (!next) return;
      saveLocalePreference(next);
      router.refresh();
    },
    [router],
  );
}
