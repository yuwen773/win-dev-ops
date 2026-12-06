export interface TriageDisk {
  drive: string;
  totalGb: number | null;
  freeGb: number | null;
  freePct: number | null;
}

export interface TriageMemory {
  totalGb: number | null;
  availGb: number | null;
  usedPct: number | null;
  commitGb: number | null;
  nonpagedGb: number | null;
}

export interface TriagePower {
  overlay: string | null;
  acSleepSec: number | null;
}

export interface TriageDetails {
  disks: TriageDisk[];
  pagefileGb: number | null;
  pagefileBloated: boolean | null;
  memory: TriageMemory;
  power: TriagePower;
  env: Record<string, number | string | boolean>;
  tunAdapters: string[];
  scatteredRoots: string[];
}

function asRecord(value: unknown): Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : {};
}

function asNumber(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function asString(value: unknown): string | null {
  return typeof value === "string" ? value : null;
}

function asBoolean(value: unknown): boolean | null {
  return typeof value === "boolean" ? value : null;
}

function asStrings(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((item): item is string => typeof item === "string") : [];
}

export function normalizeTriageDetails(raw: Record<string, unknown>): TriageDetails {
  const storage = asRecord(raw.storage);
  const memory = asRecord(raw.memory);
  const power = asRecord(raw.power);
  const envRaw = asRecord(raw.env_metrics);
  const env: Record<string, number | string | boolean> = {};
  for (const [key, value] of Object.entries(envRaw)) {
    if (typeof value === "number" || typeof value === "string" || typeof value === "boolean") {
      env[key] = value;
    }
  }
  return {
    disks: Array.isArray(raw.disks)
      ? raw.disks.map(asRecord).map((disk) => ({
          drive: asString(disk.drive) ?? "",
          totalGb: asNumber(disk.total_gb),
          freeGb: asNumber(disk.free_gb),
          freePct: asNumber(disk.free_pct),
        }))
      : [],
    pagefileGb: asNumber(storage.pagefile_gb),
    pagefileBloated: asBoolean(storage.pagefile_bloated),
    memory: {
      totalGb: asNumber(memory.total_gb),
      availGb: asNumber(memory.avail_gb),
      usedPct: asNumber(memory.used_pct),
      commitGb: asNumber(memory.commit_gb),
      nonpagedGb: asNumber(memory.nonpaged_gb),
    },
    power: {
      overlay: asString(power.overlay),
      acSleepSec: asNumber(power.ac_sleep_sec),
    },
    env,
    tunAdapters: asStrings(raw.tun_adapters),
    scatteredRoots: asStrings(raw.scattered_roots),
  };
}
