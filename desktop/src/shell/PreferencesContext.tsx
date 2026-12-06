import {
  createContext,
  useCallback,
  useContext,
  useLayoutEffect,
  useMemo,
  useState,
  type ReactNode,
} from "react";
import type { Language } from "../i18n/dict";

export type Theme = "dark" | "light";

export interface Preferences {
  theme: Theme;
  language: Language;
  reduceTransparency: boolean;
}

interface PreferencesValue extends Preferences {
  setTheme: (theme: Theme) => void;
  setLanguage: (language: Language) => void;
  setReduceTransparency: (value: boolean) => void;
}

const STORAGE_KEY = "win-dev-ops.desktop.preferences";

function defaultLanguage(): Language {
  const navigatorLanguage = typeof navigator === "undefined" ? "" : navigator.language;
  return navigatorLanguage.toLowerCase().startsWith("zh") ? "zh-CN" : "en-US";
}

function loadPreferences(): Preferences {
  const fallback: Preferences = {
    theme: "dark",
    language: defaultLanguage(),
    reduceTransparency: false,
  };
  try {
    const stored = localStorage.getItem(STORAGE_KEY);
    if (!stored) return fallback;
    const parsed = JSON.parse(stored) as Partial<Preferences>;
    return {
      theme: parsed.theme === "light" ? "light" : "dark",
      language: parsed.language === "en-US" ? "en-US" : parsed.language === "zh-CN" ? "zh-CN" : fallback.language,
      reduceTransparency: parsed.reduceTransparency === true,
    };
  } catch {
    return fallback;
  }
}

const PreferencesContext = createContext<PreferencesValue | null>(null);

export function PreferencesProvider({ children }: { children: ReactNode }) {
  const [preferences, setPreferences] = useState<Preferences>(loadPreferences);

  useLayoutEffect(() => {
    const root = document.documentElement;
    root.dataset.theme = preferences.theme;
    root.lang = preferences.language;
    root.dataset.reduceTransparency = String(preferences.reduceTransparency);
    if (preferences.reduceTransparency) {
      root.setAttribute("data-glisse-refraction", "off");
    } else {
      root.removeAttribute("data-glisse-refraction");
    }
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(preferences));
    } catch {
      return;
    }
  }, [preferences]);

  const setTheme = useCallback((theme: Theme) => {
    setPreferences((current) => ({ ...current, theme }));
  }, []);

  const setLanguage = useCallback((language: Language) => {
    setPreferences((current) => ({ ...current, language }));
  }, []);

  const setReduceTransparency = useCallback((reduceTransparency: boolean) => {
    setPreferences((current) => ({ ...current, reduceTransparency }));
  }, []);

  const value = useMemo<PreferencesValue>(
    () => ({ ...preferences, setTheme, setLanguage, setReduceTransparency }),
    [preferences, setTheme, setLanguage, setReduceTransparency],
  );

  return <PreferencesContext.Provider value={value}>{children}</PreferencesContext.Provider>;
}

export function usePreferences(): PreferencesValue {
  const value = useContext(PreferencesContext);
  if (!value) throw new Error("usePreferences must be used inside PreferencesProvider");
  return value;
}
