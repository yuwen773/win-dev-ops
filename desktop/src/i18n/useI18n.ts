import { useMemo } from "react";
import { dictionary, format, type TranslationKey } from "./dict";
import { usePreferences } from "../shell/PreferencesContext";

export function useI18n() {
  const { language } = usePreferences();
  return useMemo(
    () => ({
      language,
      t: (key: TranslationKey, params?: Record<string, string | number>) =>
        format(dictionary[language][key], params),
    }),
    [language],
  );
}
