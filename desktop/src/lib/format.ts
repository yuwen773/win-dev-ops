export function formatBytes(value: number | null, unknown: string, language?: string): string {
  if (value === null || !Number.isFinite(value) || value < 0) return unknown;
  const units = ["B", "KB", "MB", "GB", "TB"];
  let size = value;
  let unit = 0;
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit += 1;
  }
  const formatted = new Intl.NumberFormat(language, { minimumFractionDigits: unit === 0 ? 0 : 1, maximumFractionDigits: unit === 0 ? 0 : 1 }).format(size);
  return `${formatted} ${units[unit]}`;
}

export function formatNumber(value: number | null | undefined, language?: string): string {
  if (value === null || value === undefined || !Number.isFinite(value)) return "—";
  return new Intl.NumberFormat(language, { maximumFractionDigits: 2 }).format(value);
}
