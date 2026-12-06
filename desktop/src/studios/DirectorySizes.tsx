import { useEffect, useRef, useState } from "react";
import { cancelDirectoryScan, scanDirectory, type DirNode } from "../engine/client";
import { useI18n } from "../i18n/useI18n";
import { formatBytes } from "../lib/format";
import { Button, GlassSurface, Input } from "../ui/primitives";

export function DirectorySizes({ drives }: { drives: string[] }) {
  const { t } = useI18n();
  const [path, setPath] = useState("");
  const [nodes, setNodes] = useState<DirNode[]>([]);
  const [total, setTotal] = useState<DirNode | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [status, setStatus] = useState<"idle" | "starting" | "running" | "stopping" | "cancelled">("idle");
  const active = useRef<{ id: string; ready: boolean } | null>(null);

  useEffect(() => () => {
    const request = active.current;
    active.current = null;
    if (request?.ready) void cancelDirectoryScan(request.id).catch(() => {});
  }, []);

  const scan = async (root: string) => {
    if (!root.trim() || active.current) return;
    const request = { id: crypto.randomUUID(), ready: false };
    active.current = request;
    setPath(root);
    setNodes([]);
    setTotal(null);
    setProblem(null);
    setStatus("starting");
    try {
      const completed = await scanDirectory(request.id, root.trim(), event => {
        if (active.current !== request) {
          if (event.event === "started") void cancelDirectoryScan(request.id).catch(() => {});
          return;
        }
        if (event.event === "started") {
          request.ready = true;
          setStatus("running");
        } else if (event.data.depth === 0) {
          setTotal(event.data);
        } else {
          setNodes(rows => [...rows, event.data]);
        }
      });
      if (active.current === request) setStatus(completed ? "idle" : "cancelled");
    } catch (error) {
      if (active.current === request) {
        setProblem(String(error));
        setStatus("idle");
      }
    } finally {
      if (active.current === request) active.current = null;
    }
  };

  const cancel = async () => {
    const request = active.current;
    if (!request?.ready) return;
    setStatus("stopping");
    try {
      await cancelDirectoryScan(request.id);
    } catch (error) {
      if (active.current === request) {
        setProblem(String(error));
        setStatus("running");
      }
    }
  };

  const running = status === "starting" || status === "running" || status === "stopping";
  const rows = [...nodes].sort((left, right) => right.bytes - left.bytes || left.path.localeCompare(right.path));
  const unknown = t("common.unknown");
  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
      <h2 className="text-sm font-semibold">{t("storage.treeTitle")}</h2>
      <p className="text-xs text-[var(--lg-muted)]">{t("storage.treeDescription")}</p>
      <div className="flex flex-wrap items-end gap-2">
        <label className="flex min-w-56 flex-1 flex-col gap-1 text-xs">
          {t("storage.treePath")}
          <Input value={path} onValueChange={setPath} disabled={running} placeholder="C:\Users\…" onKeyDown={event => {
            if (event.key === "Enter") void scan(path);
          }} />
        </label>
        <Button size="sm" onClick={() => void scan(path)} disabled={running || !path.trim()}>{t("storage.treeScan")}</Button>
        {running && <Button size="sm" onClick={() => void cancel()} disabled={status !== "running"}>{t("storage.treeCancel")}</Button>}
      </div>
      {drives.length > 0 && (
        <div className="flex flex-wrap gap-2" aria-label={t("storage.drive")}>
          {drives.map(drive => <Button key={drive} size="sm" disabled={running} onClick={() => void scan(`${drive.replace(/:$/, "")}:\\`)}>{drive}</Button>)}
        </div>
      )}
      {running && <p role="status" className="text-xs">{t("common.running")}</p>}
      {status === "cancelled" && <p role="status" className="text-xs">{t("storage.treeCancelled")}</p>}
      {problem && <p role="alert" className="break-all text-xs">{t("common.error")} · {problem}</p>}
      {total && (
        <p role="status" className="text-xs font-medium">
          {t("storage.treeTotal", { bytes: formatBytes(total.bytes, unknown), files: total.files })}
          {!total.complete && ` · ${t("storage.treePartial")}`}
        </p>
      )}
      {rows.length > 0 && (
        <div className="max-h-80 overflow-auto">
          <table className="w-full table-fixed text-left text-xs">
            <thead><tr><th className="w-3/5 py-1">{t("storage.treePath")}</th><th>{t("storage.treeBytes")}</th><th>{t("storage.treeFiles")}</th></tr></thead>
            <tbody>{rows.map(node => (
              <tr key={node.path} className="border-t border-current/10">
                <td className="py-1"><button type="button" className="max-w-full truncate text-left underline" title={node.path} disabled={running} onClick={() => void scan(node.path)}>{node.path.split(/[/\\]/).at(-1)}</button></td>
                <td>{formatBytes(node.bytes, unknown)}{!node.complete && ` · ${t("storage.treePartial")}`}</td>
                <td>{node.files}</td>
              </tr>
            ))}</tbody>
          </table>
        </div>
      )}
    </GlassSurface>
  );
}
