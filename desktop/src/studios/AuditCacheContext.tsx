import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from "react";
import { parseAppAudit, parseEnvAudit, parseNetworkAudit, parsePerfAudit, parseStorageAudit } from "../contracts/parse";
import type {
  AppAudit,
  Domain,
  EnvAudit,
  NetworkAudit,
  PerfAudit,
  StorageAudit,
} from "../contracts/types";

const STORAGE_KEY = "wdo:specialist-audits:v1";

export interface CachedEntry<T> {
  data: T;
  cachedAt: string;
  revision: number;
}

export interface AppsCachedEntry extends CachedEntry<AppAudit> {
  targetPath: string;
}

interface PersistedCache {
  storage?: CachedEntry<StorageAudit>;
  perf?: CachedEntry<PerfAudit>;
  env?: CachedEntry<EnvAudit>;
  network?: CachedEntry<NetworkAudit>;
  apps?: AppsCachedEntry;
}

function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function restoreEntry<T>(value: unknown, check: (data: Record<string, unknown>) => boolean): CachedEntry<T> | undefined {
  if (!record(value) || typeof value.cachedAt !== "string" || !Number.isFinite(Date.parse(value.cachedAt)) ||
      typeof value.revision !== "number" || !Number.isSafeInteger(value.revision) || value.revision < 0 ||
      !record(value.data) || !check(value.data)) return undefined;
  return { data: value.data as T, cachedAt: value.cachedAt, revision: value.revision };
}

function rows(value: unknown, fields: string[]): boolean {
  return Array.isArray(value) && value.every(row => record(row) && fields.every(field => typeof row[field] === "string"));
}

function strings(value: unknown): boolean {
  return Array.isArray(value) && value.every(item => typeof item === "string");
}

function loadInitialCache(): PersistedCache {
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw) as unknown;
    if (!record(parsed)) return {};
    const apps = restoreEntry<AppAudit>(parsed.apps, data =>
      parseAppAudit(data).ok && typeof data.Keyword === "string" && typeof data.IsFlatInstall === "boolean");
    return {
      storage: restoreEntry(parsed.storage, data => parseStorageAudit(data).ok),
      perf: restoreEntry(parsed.perf, data => {
        const result = parsePerfAudit(data);
        return result.ok && rows(data.top_pool_tags, ["Tag"]) && rows(data.top_mem_groups, ["Name"]) &&
          rows(data.structured_findings, ["code", "title", "severity", "remediation_class", "rationale"]) &&
          (data.structured_findings as Record<string, unknown>[]).every(row =>
            Array.isArray(row.candidates) && row.candidates.every(record) &&
            Array.isArray(row.suggested_actions) && row.suggested_actions.every(record));
      }),
      env: restoreEntry(parsed.env, data => {
        if (!parseEnvAudit(data).ok) return false;
        const topology = data.path_topology as Record<string, Record<string, unknown>>;
        return [topology.machine, topology.user].every(plane => rows(plane.entries, ["raw", "expanded"])) &&
          record(data.env_hygiene) && record(data.env_hygiene.redacted_secret_counts) &&
          rows(data.env_hygiene.dead_env_vars, ["scope", "name", "value"]) &&
          rows(data.machine_overrides_user, ["command", "winner"]) &&
          (data.machine_overrides_user as Record<string, unknown>[]).every(row => strings(row.shadowed)) &&
          rows(data.command_resolution, ["command"]) &&
          (data.command_resolution as Record<string, unknown>[]).every(row => rows(row.candidates, ["classification", "file"]));
      }),
      network: restoreEntry(parsed.network, data =>
        parseNetworkAudit(data).ok && (data.wifi_scan === null || typeof data.wifi_scan === "string") &&
        strings((data.proxy_variables as Record<string, unknown>).User) &&
        strings((data.proxy_variables as Record<string, unknown>).Machine) &&
        rows(data.tun_adapters, ["Name"])),
      apps: apps && record(parsed.apps) && typeof parsed.apps.targetPath === "string"
        ? { ...apps, targetPath: parsed.apps.targetPath } : undefined,
    };
  } catch {
    return {};
  }
}

function persistCache(next: PersistedCache): void {
  try {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(next));
  } catch {
    // Ignore storage quota / private mode errors
  }
}

export interface AuditCacheContextValue {
  revisions: Partial<Record<Domain, number>>;
  storage: CachedEntry<StorageAudit> | null;
  perf: CachedEntry<PerfAudit> | null;
  env: CachedEntry<EnvAudit> | null;
  network: CachedEntry<NetworkAudit> | null;
  apps: AppsCachedEntry | null;
  setStorageAudit: (data: StorageAudit) => void;
  setPerfAudit: (data: PerfAudit) => void;
  setEnvAudit: (data: EnvAudit) => void;
  setNetworkAudit: (data: NetworkAudit) => void;
  setAppsAudit: (data: AppAudit, targetPath: string) => void;
}

const AuditCacheContext = createContext<AuditCacheContextValue | null>(null);

export function AuditCacheProvider({
  revision,
  revisions = {},
  children,
}: {
  revision: number;
  revisions?: Partial<Record<Domain, number>>;
  children: ReactNode;
}) {
  const [cache, setCache] = useState<PersistedCache>(loadInitialCache);
  useEffect(() => { persistCache(cache); }, [cache]);

  const updateKey = useCallback(
    <K extends keyof PersistedCache>(key: K, entry: PersistedCache[K]) => {
      setCache((prev) => ({ ...prev, [key]: entry }));
    },
    [],
  );

  const setStorageAudit = useCallback(
    (data: StorageAudit) => {
      updateKey("storage", {
        data,
        cachedAt: data.collected_at || new Date().toISOString(),
        revision,
      });
    },
    [revision, updateKey],
  );

  const setPerfAudit = useCallback(
    (data: PerfAudit) => {
      updateKey("perf", {
        data,
        cachedAt: data.captured_at || new Date().toISOString(),
        revision,
      });
    },
    [revision, updateKey],
  );

  const setEnvAudit = useCallback(
    (data: EnvAudit) => {
      updateKey("env", {
        data,
        cachedAt: data.timestamp || new Date().toISOString(),
        revision,
      });
    },
    [revision, updateKey],
  );

  const setNetworkAudit = useCallback(
    (data: NetworkAudit) => {
      updateKey("network", {
        data,
        cachedAt: data.captured_at || new Date().toISOString(),
        revision,
      });
    },
    [revision, updateKey],
  );

  const setAppsAudit = useCallback(
    (data: AppAudit, targetPath: string) => {
      updateKey("apps", {
        data,
        targetPath,
        cachedAt: new Date().toISOString(),
        revision,
      });
    },
    [revision, updateKey],
  );

  const value = useMemo<AuditCacheContextValue>(
    () => ({
      revisions,
      storage: cache.storage ?? null,
      perf: cache.perf ?? null,
      env: cache.env ?? null,
      network: cache.network ?? null,
      apps: cache.apps ?? null,
      setStorageAudit,
      setPerfAudit,
      setEnvAudit,
      setNetworkAudit,
      setAppsAudit,
    }),
    [cache, revisions, setAppsAudit, setEnvAudit, setNetworkAudit, setPerfAudit, setStorageAudit],
  );

  return <AuditCacheContext.Provider value={value}>{children}</AuditCacheContext.Provider>;
}

const noop = () => {};

const fallbackValue: AuditCacheContextValue = {
  revisions: {},
  storage: null,
  perf: null,
  env: null,
  network: null,
  apps: null,
  setStorageAudit: noop,
  setPerfAudit: noop,
  setEnvAudit: noop,
  setNetworkAudit: noop,
  setAppsAudit: noop,
};

export function useAuditCache(): AuditCacheContextValue {
  return useContext(AuditCacheContext) ?? fallbackValue;
}
