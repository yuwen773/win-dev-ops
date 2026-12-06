import { describe, expect, it } from "vitest";
import { dictionary, type TranslationKey } from "../i18n/dict";
import { describeFinding, storageFindingCopy } from "./storage";

describe("human copy model", () => {
  it("keeps both languages complete", () => {
    const keys = Object.keys(dictionary["zh-CN"]) as TranslationKey[];
    expect(Object.keys(dictionary["en-US"]).sort()).toEqual(keys.sort());
    for (const key of keys) {
      expect(dictionary["en-US"][key].length).toBeGreaterThan(0);
    }
  });

  it("covers every engine finding type in both languages", () => {
    const types = ["backflow", "unredirected", "app_cache", "updater_cache", "native_config_missing"];
    for (const type of types) {
      expect(storageFindingCopy[type]).toBeDefined();
      for (const language of ["zh-CN", "en-US"] as const) {
        const copy = describeFinding(type, language);
        expect(copy.title.length).toBeGreaterThan(0);
        expect(copy.explanation.length).toBeGreaterThan(0);
        expect(copy.risk.length).toBeGreaterThan(0);
        expect(copy.reversibility.length).toBeGreaterThan(0);
      }
    }
  });

  it("falls back for unknown finding types", () => {
    expect(describeFinding("something_new", "en-US").title).toBe("Unclassified storage finding");
  });
});
